# nix

NixOS and nix-darwin configurations for my machines. They live in the
[`maybe` monorepo](../README.md) at `nix/` and are mirrored read-only to
[GitHub](https://github.com/evanriley/nix). They depend on private inputs and
secrets, so they won't build as-is elsewhere.

This is a personal project, source available under the [MIT License](LICENSE).
It takes no outside contributions, and the mirror takes no issues or pull
requests. Report a serious problem, such as a security hole, by email to
[evan@evanriley.com](mailto:evan@evanriley.com).

| Host | Hardware | System | Status |
| --- | --- | --- | --- |
| `cinderace` | Desktop: Ryzen 7 9800X3D, Radeon RX 9070 XT | NixOS, x86_64-linux | Active |
| `ninetales` | MacBook Pro, M1 Pro | nix-darwin, aarch64-darwin | Active |
| `blaziken` | Server: OVH KS-5, Xeon E3-1270 v6, 32 GB | NixOS, x86_64-linux | Active |
| `ci-builder` | GCE Spot VM, c4d-highcpu-16 or c3d-highcpu-30 | NixOS, x86_64-linux | Active |

## Usage

```sh
git clone ssh://evan@git.pis.fyi:29418/maybe ~/maybe
```

The flake is in `~/maybe/nix`. The root README covers the
[Gerrit workflow](../README.md) for contributing changes.

| | cinderace | ninetales |
| --- | --- | --- |
| Apply system | `nh os switch` | `nh darwin switch` |
| Apply home | `nh home switch` | `nh home switch` |
| Build only | `nh os build`, `nh home build` | `nh darwin build`, `nh home build` |
| Roll back system | `nh os rollback` | `sudo darwin-rebuild --rollback` |
| Roll back home | `home-manager generations`, then `<path>/activate` | `home-manager generations`, then `<path>/activate` |

blaziken has no Home Manager configuration. Deploy it from any host with SSH
access over Tailscale, using [deploy-rs](https://github.com/serokell/deploy-rs)
from the dev shell:

```sh
cd ~/maybe/nix && nix develop -c deploy .#blaziken
```

deploy-rs rolls back automatically when the activation fails. Build without
deploying:

```sh
nix build ~/maybe/nix#nixosConfigurations.blaziken.config.system.build.toplevel
```

Update inputs with `nix flake update --flake ~/maybe/nix`; `berkeley-mono`,
`monobiome` and `lanzaboote` are updated by hand.

### Nightly deploy

`blaziken-deploy.timer` starts `blaziken-deploy.service` daily at 06:30. It
deploys the tip of Gerrit `main` once one of its Buildkite builds passed: it
fetches Gerrit `main` into `/var/lib/blaziken-deploy/maybe.git`, lists the
Buildkite builds of the tip commit, builds the blaziken toplevel for the tip,
and switches to it.

- The deploy never picks an older commit. While a build of the tip is still
  running, it exits successfully without deploying. When no build of the tip
  passed (all failed, canceled or blocked, or none exists), it fails and the
  heartbeat reports the unit; retry the build on buildkite.com or merge a fix,
  then start `blaziken-deploy.service`.

- The deploy refuses to run unless borgmatic succeeded within the last 36
  hours (the stamp `/var/lib/blaziken-deploy/backup-succeeded`).
- `blaziken-health-check` runs before and after the switch. It checks failed
  units, the units and sites listed in `monitoring.nix`, the TCP ports 22, 25,
  465, 993, 4190 and 29418 on localhost, and the Tailscale backend state.
- A failed switch, or a failure absent from the pre-switch check that persists
  for 5 minutes after it, switches blaziken back to the previous system and
  fails the unit. The heartbeat reports the failed unit.
- A commit that is already running is a no-op.
- After the switch, the deploy compares the booted system with the new one by
  kernel, initrd, kernel modules and kernel parameters. When they match, it
  pins the running system as the last-good boot entry. When they differ, it
  boots the new kernel by kexec as a trial ([kernel trials](#kernel-trials)).

#### Kernel trials

blaziken has no IPMI or console, so a kernel that does not boot would need a
rescue on site. A trial boots the new kernel by `kexec` with the hardware
watchdog (`intel_oc_wdt`) armed across the jump:

- The trial kernel has `boot_trial=1` on its command line and a 300 s hardware
  watchdog timeout (`intel_oc_wdt.heartbeat`). systemd's own watchdog is off
  until the trial is confirmed.
- `boot-trial-confirm.service` runs `blaziken-health-check` every 30 s for up
  to 4 minutes. When it passes, the booted system becomes the last-good entry
  (profile `system-profiles/lastgood`, submenu `NixOS - Profile 'lastgood'`,
  GRUB `saved_entry`) and the systemd watchdogs come back. When it keeps
  failing, the unit reboots the machine.
- A kernel panic (`panic=10`), a hang in the initrd or stage 2, or a failed
  health check ends in a platform reset. GRUB boots `saved_entry`, the last
  confirmed system, and `boot-trial-fallback.service` fails with `fell back
  from <kernel>` and starts `blaziken-deploy.service`, which redeploys `main`
  on the old kernel. The deploy unit then fails at its end until the kernel
  line is removed, so the heartbeat reports it.
- Each trialled boot identity is appended to
  `/var/lib/blaziken-deploy/boot-attempted`, and the same identity is never
  trialled twice automatically. To retry a kernel, remove its line:

  ```sh
  sudoedit /var/lib/blaziken-deploy/boot-attempted
  sudo systemctl start blaziken-deploy
  ```

- `boot-trial-pin` and `boot-trial-start <toplevel>` refuse to run on a trial
  boot that has not been confirmed.
- `boot-trial-start` refuses, before pinning or loading a kernel and without
  recording an attempt, unless the watchdog will be armed across the kexec. It
  prints every unmet condition and exits 1, so `blaziken-deploy` fails:
  - the running kernel has `watchdog.stop_on_reboot=0` on its command line;
  - the candidate's `kernel-params` has `watchdog.stop_on_reboot=0`;
  - the candidate has `boot-trial-confirm.service`, so its trial boot confirms
    itself;
  - systemd's `KExecWatchdogUSec` equals `bootTrial.trialSeconds`;
  - `/sys/class/watchdog/<bootTrial.watchdogDevice>/state` is `active`.

A trial needs `watchdog.stop_on_reboot=0` on the kernel it starts from. After
the first deploy of this mechanism, reboot once with the OVH manager open, then
pin the new boot:

```sh
sudo reboot
sudo boot-trial-pin
```

`boot-trial-pin` pins the running system when it has the booted kernel, initrd,
modules and parameters, and the booted system otherwise. It is a no-op when
that system is already pinned. The pinned profile keeps 2 generations.

Trials need the saved GRUB entry, so `boot.loader.grub.default` is
`${saved_entry}`; never write `saved_entry` with `grub-reboot`. To stop
trialling, remove `nixos.boot-trial` from `modules/hosts/blaziken/configuration.nix`
and the `bootTrial` block from `deploy.nix`.

`nix build .#blaziken-boot-trial-test -L` runs the trial scenarios (panic,
stage 2 hang, initrd hang, failed health check, healthy trial, refused trial
without an armed watchdog) in a VM with a
2-disk md RAID1 and EFI GRUB; CI does not run it.

Run it by hand, or deploy a toplevel already in blaziken's store (the backup
gate applies to both):

```sh
sudo systemctl start blaziken-deploy
sudo blaziken-deploy --toplevel /nix/store/<hash>-nixos-system-blaziken-<version>
```

Stop the nightly deploy:

```sh
sudo systemctl disable --now blaziken-deploy.timer
```

`sudo blaziken-health-check` runs the shared check by hand.

CI runs on [Buildkite](https://buildkite.com/riley-industries/maybe) on the
`blaziken` agents and builds what changed in `legacyPackages.x86_64-linux.ci`
([how the pipeline works](../README.md#ci)): the flake checks, the
cinderace, blaziken and ci-builder toplevels, and an evaluation of the home
configurations and of ninetales, which cannot be built on x86_64-linux. The
toplevels are pushed to the `evanriley` cachix so switches substitute from it.

After a bad update, restore the previous lock and switch again:

```sh
git -C ~/maybe checkout HEAD~1 -- nix/flake.lock
```

`nh home switch` needs GitHub SSH access to fetch the private
`evanriley/berkeley-mono` input; `orca2` and `manta` live in the monorepo.

### Remote work

ninetales works on cinderace over the tailnet. cinderace runs sshd (key-only,
ed25519 host key) and Eternal Terminal on port 2022, both opened on
`tailscale0` only. Tailscale SSH is off (`--ssh=false`). ninetales pins
cinderace's host key from `meta.hostKeys.cinderace` in
`/etc/ssh/ssh_known_hosts`.

`ssh cinderace` shares one connection for 10 minutes after the last session
closes (ControlMaster). Close it early:

```sh
ssh -O exit cinderace
```

`et cinderace` opens a session that survives sleep and network changes; `t`
then attaches tmux.

Copying in tmux (copy mode `y`) or in nvim inside tmux goes to the clipboard
of the attached terminal through OSC 52. nvim's `p` inside tmux reads that
clipboard; Ghostty allows the read without a prompt
(`clipboard-read = allow`).

### Secrets

Secrets are [agenix](https://github.com/ryantm/agenix) files in `secrets/`,
decrypted at boot with each host's SSH key. Editing needs a YubiKey; the paper
key is the recovery recipient.

Edit a secret:

```sh
cd ~/maybe/nix/secrets
nix develop ~/maybe/nix -c agenix -e <path>.age -i ~/.config/age/yubikeys.txt
```

Add a secret:

1. Add it to `secrets/secrets.nix`: `hostSecrets "<host>" [ "<name>.age" ]` for one
   host, or `shared [ "<host>" … ] "<name>.age"` for several.
2. Create it with the edit command above.
3. Declare it: `age.secrets.<name>.file = inputs.self + "/secrets/<path>.age";`
4. `git add` the `.age` file and switch.

After changing recipients in `secrets/secrets.nix`, rekey:

```sh
cd ~/maybe/nix/secrets
nix develop ~/maybe/nix -c agenix -r -i ~/.config/age/yubikeys.txt
```

### Shell history

[Atuin](https://atuin.sh) syncs shell history between hosts, encrypted with
`secrets/atuin-key.age`, which every host in `hosts` in `secrets/secrets.nix`
decrypts. Log in once per host:

```sh
atuin login -u <username>
```

### DeepSeek Harness

[`dsh`](https://github.com/deepseek-ai/deepseek-harness) runs as a planner,
worker and reviewer team. `dsh-tui` starts the terminal UI
([dsh-tui](https://github.com/ccch1mneyyy/dsh-TUI)) and `dsh-web` starts the web
UI on `127.0.0.1:3080`. Both read the same config:

| Role | Model | Route |
| --- | --- | --- |
| orchestrator (main session) | Sonnet 5.5 | Anthropic API |
| worker | DeepSeek V4.1 Flash | CoralBricks |
| reviewer | GLM 5.3 Flash | OpenRouter, FP8 endpoints with 1.05M context and at least 131K output |

The orchestrator has no edit tools and delegates through the `worker` and
`reviewer` tools. Specs go through plan mode.

dsh cannot send OpenRouter provider routing, so the OpenRouter models are
`<model>@preset/<slug>` ids and the presets hold the routing. Create or refresh
them after the first switch, and whenever OpenRouter's endpoint lists change:

```sh
dsh-openrouter-presets --dry-run
dsh-openrouter-presets
```

The wrappers read the Anthropic, OpenRouter, CoralBricks and Kagi keys from
`/run/agenix`, install the profile's plugins with pnpm when the generated
manifest changes, and disable telemetry. `dsh-tui` also preloads a script that
rejects the TUI's own update-check requests, which no setting disables.

| File | Applies to |
| --- | --- |
| `home/config/ai/dsh/cordis.patch.yml` | every profile: models, presets, MCP servers, LSP, hooks bridge |
| `home/config/ai/dsh/profiles/<profile>.cordis.patch.yml` | one profile |
| `home/config/ai/dsh/AGENTS.md` | `~/.dsh/AGENTS.md` |
| `modules/programs/dsh.nix` | wrappers, pinned plugins, `~/.dsh/hooks.json` |

Plugin versions: the `@deepseek-ai/*` packages follow the `dsh` version from the
`llm-agents` input. `dsh-tui` and `dsh-better-sidebar` are pinned in
`modules/programs/dsh.nix`; check their peer ranges against the new `dsh`
version when bumping. Never run `/update` in the TUI.

## blaziken

A headless server, updated with deploy-rs and a nightly deploy. It has
key-only SSH and is administered over Tailscale. Its disks are an mdadm RAID1
pair (`disko.nix`) with GRUB on both. It imports `nixos.server` and
`nixos.backup`; secrets are in `secrets/blaziken/`.

| Service | Address | Module in `modules/hosts/blaziken/` |
| --- | --- | --- |
| nginx, wildcard ACME cert, HSTS | `*.pis.fyi` | `nginx.nix`, `hsts.nix` |
| Homepage behind Anubis | `pis.fyi` | `homepage/` |
| Gerrit behind Anubis, Pocket ID login | `git.pis.fyi` | `gerrit.nix` |
| cgit behind Anubis | `code.pis.fyi` | `gerrit.nix` |
| zoekt code search behind Anubis | `cs.pis.fyi` | `code-search.nix` |
| git-bug read-only web UI behind Anubis | `bugs.pis.fyi` | `git-bug.nix` |
| git-bug web UI behind Anubis, Pocket ID login | `bugs-edit.pis.fyi` | `git-bug.nix` |
| Pocket ID (OIDC provider) | `id.pis.fyi` | `pocket-id.nix` |
| NewsBlur RSS reader, newsletters | `news.pis.fyi` | `newsblur.nix` |
| RusTiCal CalDAV/CardDAV, Pocket ID login | `dav.pis.fyi` | `rustical.nix` |
| KOReader sync (crosspoint-sync), Hardcover connector | `kosync.pis.fyi` | `kosync.nix` |
| Change short links | `cl.pis.fyi/<n>` | `gerrit.nix` |
| Bug short links | `b.pis.fyi/<id>` | `git-bug.nix` |
| Other subdomains redirect home | `*.pis.fyi` | `nginx.nix` |
| Mail (Postfix, Dovecot, rspamd, ManageSieve) | `mail.pis.fyi` | `mail.nix` |
| Roundcube webmail | `mail.pis.fyi` | `roundcube.nix` |
| rspamd web UI, Pocket ID login | `rspamd.pis.fyi` | `rspamd-ui.nix` |
| Autoconfig and MTA-STS policies | `autoconfig.pis.fyi`, `mta-sts.*` | `mail-discovery.nix` |
| fail2ban jails (mail, Roundcube, kosync) | host | `fail2ban.nix` |
| Buildkite agents (two) | queue `blaziken` | `buildkite.nix` |
| Gerrit-to-Buildkite webhook | local | `ci-trigger.nix` |
| Spot builder launcher | GCE, queue `spot-builders` | `ci-spot-poller.nix` |
| Fallback Buildkite agent, on demand | queue `spot-builders` | `buildkite.nix` |
| Borg backups | BorgBase | `backup.nix` |
| Nightly deploy, health check | 06:30 timer | `deploy.nix`, `monitoring.nix` |
| RAID, disk and service alerts | healthchecks.io | `monitoring.nix` |

### Mail

`mail.nix` runs simple-nixos-mailserver (Postfix, Dovecot with full-text search
and ManageSieve, and rspamd) on `mail.pis.fyi`, with Roundcube webmail
(`roundcube.nix`) on the same hostname. It serves `pis.fyi`; `evanriley.com`,
`evanriley.dev`, `evanriley.me` and `evanriley.net` are on iCloud Mail.

- `postmaster@`, `abuse@`, `gerrit@`, `news@`, `dmarc@` and `tlsrpt@pis.fyi`
  forward to `evan@evanriley.com` on iCloud, with SRS. Other `pis.fyi`
  addresses are rejected.
- The `evan@evanriley.com` Dovecot mailbox holds the mail from before the move
  to iCloud and receives no new mail.
- Local mail (`gerrit@pis.fyi` and NewsBlur on the `podman-nb` bridge) submits
  through Postfix on port 25 and may relay only to `evan@evanriley.com`. SASL
  authentication is disabled on port 25 and enabled only on port 465
  (`submissions`), with IMAP on port 993 and ManageSieve on port 4190.
- `newsletters.news.pis.fyi` delivers incoming newsletters to NewsBlur over a
  Postfix pipe transport (`newsblur-newsletter`).
- `mail-discovery.nix` serves Mozilla autoconfig XML and `mta-sts.txt` (`mode:
  enforce`, `max_age: 604800`) for `pis.fyi`, and an `mta-sts.txt` in `mode:
  testing` listing `mail.pis.fyi` and the iCloud MX hosts for the
  `evanriley.*` domains.

Cloudflare DNS records for `pis.fyi` (all DNS-only):

- `A`/`AAAA` for `pis.fyi`, `*.pis.fyi` and `mail.pis.fyi`: `147.135.1.187` and
  `2604:2dc0:100:bb::1`.
- `MX` for `pis.fyi` and `newsletters.news.pis.fyi`: `10 mail.pis.fyi`.
- `TXT` for `pis.fyi`: `v=spf1 mx -all`.
- `TXT` for `_dmarc`: `v=DMARC1; p=quarantine; rua=mailto:dmarc@pis.fyi`.
- `TXT` for `mail._domainkey`: the contents of `/var/dkim/pis.fyi.mail.txt`,
  with the quoted `p=` chunks joined and the quotes and spaces removed.
- `TXT` for `_mta-sts`: `v=STSv1; id=20261103`.
- `TXT` for `_smtp._tls`: `v=TLSRPTv1; rua=mailto:tlsrpt@pis.fyi`.
- PTR for both addresses, set in the OVH panel: `mail.pis.fyi`.

DKIM keys are generated at activation; `/var/dkim` and `/var/vmail` are in the
Borg backup. A lost DKIM key needs a new selector.

`mailserver.localDnsResolver` makes kresd the only system resolver. `mail.nix`
forwards the `ts.net` suffix to Tailscale's resolver at `100.100.100.100` in
`services.kresd.extraConfig`, a stub zone without DNSSEC validation, to keep
MagicDNS names resolving.

### Domain change

`maybemaybe.lol` and every subdomain 301 to the same path on `pis.fyi`
(`nginx.nix`, second ACME cert). `git.maybemaybe.lol:29418` still serves SSH
while its DNS record exists.

Pocket ID passkeys are bound to the hostname, so after the move they must be
re-registered at `id.pis.fyi` with a one-time access token created on blaziken:
`pocket-id one-time-access-token <username>`, run with the service's
environment (see `pocket-id --help`).

The Gerrit and git-bug OIDC clients need callback URLs
`https://git.pis.fyi/oauth` and `https://bugs-edit.pis.fyi/oauth2/callback`
added in Pocket ID.

### Gerrit state outside Nix

Gerrit keeps its project and access configuration in git, on
`refs/meta/config` of each repository, not in this flake. The Borg bundles
(see [Gerrit](#gerrit)) restore it; a Gerrit set up from scratch needs it
recreated by hand. CI depends on:

- `maybe`, `webhooks.config`: remote `buildkite` posts `patchset-created` and
  `ref-updated` to `http://127.0.0.1:8470/gerrit` (`ci-trigger.nix`).
- `maybe`, `project.config`: `submit.action = fast forward only`; access is
  inherited from All-Projects.
- All-Projects, `project.config`:
  - The `Verified` label (-1..+1) and its submit requirement, which does not
    apply to `refs/meta/config`.
  - `label-Verified = -1..+1 group CI` on `refs/heads/*`.
  - `read = group Anonymous Users` on `refs/heads/*`, which makes the
    repository public.
  - No `push` on `refs/heads/*`; changes reach `main` only by submit.
- Groups: `buildkite` in CI; `evan` in Administrators.

Read or edit a project's configuration:

```sh
git fetch ssh://evan@git.pis.fyi:29418/<project> refs/meta/config
git checkout FETCH_HEAD
git push ssh://evan@git.pis.fyi:29418/<project> HEAD:refs/for/refs/meta/config
```

The Access page in the web UI edits the same files.

### Pocket ID setup

Pocket ID is the OIDC identity provider at `id.pis.fyi`. Its
encryption key is `secrets/blaziken/pocket-id-key.age`; users, passkeys and
OIDC clients live in its SQLite database, not in this flake. nginx answers
404 to its first-run signup request (`/api/signup/setup`), because until the
first user exists that request makes any caller an admin. To set up an empty
database, remove that location in `pocket-id.nix`, deploy, create the admin
user and passkey at [the setup page](https://id.pis.fyi/setup) at once,
then restore the location and deploy again.

Gerrit logs in through a Pocket ID OIDC client with callback URL
`https://git.pis.fyi/oauth`. `gerrit.nix` sets the client ID; the client
secret is `secrets/blaziken/gerrit-oidc-secret.age`, which Gerrit's `preStart`
writes into `etc/secure.config`. A Pocket ID login maps to a Gerrit account by
the external ID `discovery-oauth:<Pocket ID user ID>`; an account created
before the switch needs that external ID added to `refs/meta/external-ids` in
All-Users before its first Pocket ID login.

The login runs on the `gerrit-oauth-provider` plugin (`oauth-discovery.jar`
from [davido/gerrit-oauth-provider](https://github.com/davido/gerrit-oauth-provider),
fetched in `gerrit.nix`).

git-bug editing at `bugs-edit.pis.fyi` sits behind oauth2-proxy, and the rspamd
web UI at `rspamd.pis.fyi` sits behind `oauth2-proxy-rspamd` (`rspamd-ui.nix`).
Both log in through Pocket ID with callback URLs
`https://bugs-edit.pis.fyi/oauth2/callback` and
`https://rspamd.pis.fyi/oauth2/callback`, admitting only `evan@evanriley.com`,
whose email must be marked verified in Pocket ID. `git-bug.nix` sets the client
ID; the client secret is `secrets/blaziken/git-bug-oidc-secret.age` and the
cookie secret is `secrets/blaziken/oauth2-proxy-cookie-secret.age`. The
read-only git-bug instance at `bugs.pis.fyi` restarts after each sync that
pushes new bug refs.

### Spot builders

The `spot-builders` Buildkite queue runs on GCE Spot VMs booted from the
`ci-builder` image. `.buildkite/pipeline.sh` sends big-parallel steps there;
`CI_HEAVY_QUEUE=blaziken` on a manual build keeps them on blaziken.

- `ci-spot-poller.service` on blaziken (`ci-spot-poller.nix`) runs as
  `buildkite-agent-main`. Every 30 seconds it:
  - reads the queue's scheduled jobs and idle agents from the Buildkite agent
    metrics API;
  - launches one VM per unserved job, `c4d-highcpu-16` first and then
    `c3d-highcpu-30`, in `us-central1-a`, `-b`, `-c` and `-f`, keeping at most
    `CI_SPOT_MAX_INSTANCES` (default 4) VMs labelled `maybe-ci=true`;
  - deletes labelled VMs that are stopped, not ready after 15 minutes, or older
    than 6 hours 15 minutes.
- Each VM receives the ci-builder toplevel that `ci.sh publish` last recorded
  in `/var/lib/buildkite-agent-main/ci-builder-system`. Its startup script
  switches to that system, starts one agent and sets the guest attribute
  `ci-builder/ready`. The agent exits after 3 idle minutes and the VM powers
  off; GCE deletes any VM after 6 hours.
- `buildkite-agent-spot-fallback.service` on blaziken serves the same queue as
  the untrusted `buildkite-agent-blaziken` user and never starts at boot.
  While jobs are queued, the poller starts it through `ci-spot-fallback.path`
  when every launch failed with no VM alive, when the ci-builder system file
  is missing or invalid, or when no VM has been ready for 5 minutes. It runs
  one job per start and exits after it, or after 5 idle minutes. While the
  poller still needs the fallback, its next request starts the agent again.
- The CI cache is the GCS bucket `ci-builder-512119-maybe-ci-cache`, read and
  written as an S3 binary cache (`ci-builder/cache.nix`). The poller passes the
  `ci-cache-writer` HMAC credentials and the `maybe-ci-1` signing key to each
  VM as metadata; the startup script stores them root-only, and a 404 leaves
  the VM without the cache. After each build of a `big-parallel` derivation,
  the root post-build hook copies its outputs and their closure, minus paths
  already in the bucket, signed by `maybe-ci-1`. A failed upload is logged and
  never fails the build. blaziken substitutes from the bucket with the
  `ci-cache-reader` credentials, after cache.nixos.org, and builds a path
  itself when the bucket lacks it. A step on blaziken whose derivation closure
  contains a heavy step's derivation waits for that step, with
  `allow_dependency_failure` so it builds the path itself when the heavy step
  fails, and substitutes its outputs from the bucket. Narinfo files and NARs
  are deleted 7 days after upload and soft delete is off, so the bucket holds
  about a week of builds. `nix-cache-info` stays: the reader may not write, so
  blaziken cannot use the bucket without it.

The poller logs each launch, deletion and fallback request; read them with
`journalctl -u ci-spot-poller`. Until `secrets/blaziken/gcp-ci-key.age` holds
a service-account key, it logs the error and queued jobs run on the fallback
agent.

One-time setup, in a shell with gcloud (`nix shell nixpkgs#google-cloud-sdk`):

1. Create the network, firewall, custom role and service account, and the CI
   cache bucket and its writer and reader accounts, in a gcloud project:

   ```sh
   gcloud config set project <project>
   ~/maybe/nix/gcp/ci-spot.sh
   ```

   The firewall allows egress to TCP 80 and 443 only and no ingress. Traffic
   to the metadata server at 169.254.169.254, including DNS, is not subject to
   VPC firewall rules.
2. Run the commands the script prints. They create a key for `maybe-ci-spot`,
   encrypt it into `secrets/blaziken/gcp-ci-key.age` and shred the plaintext,
   and create the cache HMAC keys for `secrets/blaziken/ci-cache-writer.age`
   and `ci-cache-reader.age`.
3. Build the image and add it to the `ci-builder` family through a Cloud
   Storage bucket in the project:

   ```sh
   nix build ~/maybe/nix#nixosConfigurations.ci-builder.config.system.build.googleComputeImage -o ci-builder-image
   gcloud storage cp ci-builder-image/*.raw.tar.gz gs://<bucket>/ci-builder.raw.tar.gz
   gcloud compute images create ci-builder-<yyyymmdd> --source-uri=gs://<bucket>/ci-builder.raw.tar.gz --family=ci-builder --guest-os-features=UEFI_COMPATIBLE,GVNIC --storage-location=us-central1
   gcloud storage rm gs://<bucket>/ci-builder.raw.tar.gz
   rm ci-builder-image
   ```

   VMs boot the newest image in the family and then switch to the published
   system, so the image needs a rebuild only when its boot path changes.
4. Create the `spot-builders` queue in the Buildkite cluster.
5. Commit the key and deploy blaziken.

## Adding a host

Profiles in `modules/profiles/`:

| Module | Contents |
| --- | --- |
| `nixos.base`, `darwin.base` | Nix, agenix, user, locale, networking, fish |
| `nixos.server` | Nix, agenix, user, locale, networking, fish, zram |
| `nixos.workstation` | `base` plus boot, zram, NextDNS, YubiKey, noctalia-greeter, umbriel, Plymouth, audio, Bluetooth, fonts |
| `homeManager.cli` | Home basics, dotfiles, shell, Atuin, git, jj, Neovim, theme, agent config |
| `homeManager.workstation` | `cli` plus browsers, Discord, mpv, Bitwarden, YubiKey tools |
| `homeManager.desktop` | `workstation` plus the Linux session, umbriel and desktop apps |

1. Create `modules/hosts/<host>/configuration.nix` with
   `flake.nixosConfigurations.<host>` (or `darwinConfigurations`) and a
   `flake.modules.nixos.<host>` module that imports `base`, `server` or
   `workstation` and the features it needs, and sets `networking.hostName` and
   `system.stateVersion`. A `flake.modules.homeManager.<host>` module that
   imports `cli`, `workstation` or `desktop` and sets `home.stateVersion` adds
   `homeConfigurations."evan@<host>"`.
2. Add the host's `/etc/ssh/ssh_host_ed25519_key.pub` to `hosts` in
   `secrets/secrets.nix`, which makes it a recipient of `atuin-key.age`. On
   NixOS, add it to `evan-password.age`. Add it to any other shared secret it
   uses, then rekey.
3. For `backup`: create a BorgBase repository, add its ID to `repos` in
   `modules/services/backup.nix`, and create `<host>/borg-passphrase.age` and
   `<host>/borg-ssh-key.age`. Modules add their own state to
   `services.borgmatic.configurations.home`.
4. For `syncthing`: add the device ID to `devices` in
   `modules/services/syncthing.nix`. On NixOS, also create
   `<host>/syncthing-cert.age` and `<host>/syncthing-key.age`.
5. Add the host to the machine lists in
   `home/config/ai/skills/nix-environment/SKILL.md`,
   `home/config/ai/pi/AGENTS.md` and `home/config/ai/dsh/AGENTS.md`.
6. Add the host to `legacyPackages.ci` in `modules/flake/ci.nix`: `targets`
   for a NixOS host, which CI builds, or `evalOnly` for a darwin host. For a
   server, also add a deploy-rs node in `modules/flake/deploy.nix`.

## First-time setup

### ninetales

1. Install [Lix](https://lix.systems/install/) and [Homebrew](https://brew.sh).
2. Create the host's SSH key, add `~/.ssh/id_ed25519.pub` to GitHub, to
   Gerrit (Settings → SSH Keys) and to `meta.user.sshKeys` in
   `modules/flake/meta.nix` (blaziken and cinderace both read it), then clone:

   ```sh
   ssh-keygen -t ed25519 -f ~/.ssh/id_ed25519 -C evan@ninetales
   git clone ssh://evan@git.pis.fyi:29418/maybe ~/maybe
   ```

3. Apply the system, then home:

   ```sh
   sudo nix run --inputs-from ~/maybe/nix nix-darwin -- switch --flake ~/maybe/nix#ninetales
   nix run --inputs-from ~/maybe/nix home-manager -- switch --flake ~/maybe/nix#evan@ninetales
   ```

Then, by hand:

- Grant Accessibility to OmniWM and skhd, and Input Monitoring to OmniWM.
- Tailscale app: allow its VPN configuration, log in, and turn off Use
  Tailscale DNS (NextDNS resolves, forwarding `ts.net` to MagicDNS).
- In Firefox, `about:profiles` → Create a New Profile → Choose Folder
  `~/Library/Application Support/org.nixos.firefox/Profiles/default` → Set as
  default profile.
- System Settings → Spotlight: exclude `~/maybe`.
- If a Dock icon shows `?`, run `killall Dock`.
- Log in to Atuin (see [Shell history](#shell-history)).

### cinderace

1. Boot the NixOS installer, clone with
   `git clone ssh://evan@git.pis.fyi:29418/maybe ~/maybe`, and
   partition and mount the disks with disko.
2. Restore the host SSH key and the Secure Boot keys from Borg into `/mnt`
   (see [Restoring from Borg](#restoring-from-borg)). The agenix secrets,
   including the login password, only decrypt with that host key.

   ```sh
   cd /mnt
   sudo -E nix shell nixpkgs#borgbackup -c borg extract ::<archive> etc/ssh/ssh_host_ed25519_key etc/ssh/ssh_host_ed25519_key.pub var/lib/sbctl
   ```

3. `nixos-install --flake ~/maybe/nix#cinderace`
4. After the first login, log in to Atuin (see
   [Shell history](#shell-history)).

## Restoring from Borg

All three hosts back up daily to BorgBase; `repos` in
`modules/services/backup.nix` maps each host to its repository.

```sh
sudo borgmatic repo-list --last 5
sudo borgmatic extract --archive latest --path <home>/<path> --destination /tmp/restore
```

`<home>` is `home/evan` on cinderace, `Users/evan` on ninetales and
`home/evan` on blaziken.

On a new machine, borgmatic has no credentials yet. The passphrase and the key
export (`borg-key-<host>`) are in Bitwarden; the SSH key decrypts with a
YubiKey:

```sh
cd ~/maybe/nix/secrets
nix develop ~/maybe/nix -c agenix -d <host>/borg-ssh-key.age -i ~/.config/age/yubikeys.txt > /tmp/borg-ssh-key
chmod 600 /tmp/borg-ssh-key
export BORG_RSH="ssh -i /tmp/borg-ssh-key" BORG_REPO="ssh://<repo>@<repo>.repo.borgbase.com/./repo"
nix shell nixpkgs#borgbackup -c borg list
nix shell nixpkgs#borgbackup -c borg extract ::<archive> <path>
```

### Gerrit

blaziken backs up `/var/lib/gerrit` live and, before each run, a
`git bundle --all` of every repository in `/var/backup/gerrit/`. The bundles
are consistent snapshots of all refs: review history (`refs/changes/*`,
NoteDb), bugs (`refs/bugs/*`), accounts (All-Users) and access rules
(All-Projects).

1. Stop Gerrit: `sudo systemctl stop gerrit`.
2. Extract `var/lib/gerrit` and `var/backup/gerrit` from the archive.
3. If a repository in `/var/lib/gerrit/git` is damaged, replace it with a
   mirror of its bundle, owned by `gerrit`:

   ```sh
   sudo -u gerrit git clone --mirror /var/backup/gerrit/<name>.bundle /var/lib/gerrit/git/<name>.git
   ```

4. Rebuild the search index, then start Gerrit:

   ```sh
   sudo -u gerrit $(systemctl show -P ExecStart gerrit | grep -oE '/nix/store/[^ ]+/bin/gerrit' | head -1) reindex -d /var/lib/gerrit
   sudo systemctl start gerrit
   ```

### Pocket ID

blaziken backs up `/var/lib/pocket-id` live, except for the database files.
Before each run, `pocket-id-sqlite-backup.service` writes a consistent copy of
`data/pocket-id.db` to `data/backup.sqlite3` with SQLite's online backup.

1. Stop Pocket ID: `sudo systemctl stop pocket-id`.
2. Extract the data directory, replace the database with the backup copy and
   give it back to `pocket-id`:

   ```sh
   sudo borgmatic extract --archive latest --path var/lib/pocket-id --destination /
   sudo rm -f /var/lib/pocket-id/data/pocket-id.db-wal /var/lib/pocket-id/data/pocket-id.db-shm
   sudo cp /var/lib/pocket-id/data/backup.sqlite3 /var/lib/pocket-id/data/pocket-id.db
   sudo chown pocket-id:pocket-id /var/lib/pocket-id/data/pocket-id.db
   ```

3. Start Pocket ID: `sudo systemctl start pocket-id`.

### RusTiCal

blaziken backs up `/var/lib/private/rustical` live, except for the database
files. Before each run, `rustical-sqlite-backup.service` writes a consistent
copy of `db.sqlite3` to `backup.sqlite3`.

1. Stop RusTiCal: `sudo systemctl stop rustical`.
2. Extract the state directory and replace the database with the backup copy.
   `mv` keeps the owner that the archive stored for `backup.sqlite3`, which
   is the service's dynamic user; systemd fixes the ownership of the directory
   when the service starts.

   ```sh
   sudo borgmatic extract --archive latest --path var/lib/private/rustical --destination /
   sudo rm -f /var/lib/private/rustical/db.sqlite3-wal /var/lib/private/rustical/db.sqlite3-shm
   sudo mv /var/lib/private/rustical/backup.sqlite3 /var/lib/private/rustical/db.sqlite3
   ```

3. Start RusTiCal: `sudo systemctl start rustical`.

### crosspoint-sync

blaziken backs up `/var/lib/private/crosspoint-sync` live, except for the
database files. Before each run, `crosspoint-sync-sqlite-backup.service`
writes a consistent copy of `crosspoint.db` to `backup.sqlite3`.

1. Stop crosspoint-sync: `sudo systemctl stop crosspoint-sync`.
2. Extract the state directory and replace the database with the backup copy.
   `mv` keeps the owner that the archive stored for `backup.sqlite3`, which
   is the service's dynamic user; systemd fixes the ownership of the directory
   when the service starts.

   ```sh
   sudo borgmatic extract --archive latest --path var/lib/private/crosspoint-sync --destination /
   sudo rm -f /var/lib/private/crosspoint-sync/crosspoint.db-wal /var/lib/private/crosspoint-sync/crosspoint.db-shm
   sudo mv /var/lib/private/crosspoint-sync/backup.sqlite3 /var/lib/private/crosspoint-sync/crosspoint.db
   ```

3. Start crosspoint-sync: `sudo systemctl start crosspoint-sync`.

### NewsBlur

Before each backup run, `newsblur-dump.service` writes `newsblur.pgdump` and
`mongo.archive.gz` to `/var/backup/newsblur/`. blaziken also backs up
`/var/lib/redis-newsblur`.

1. Stop the NewsBlur app services and Redis (keep `postgresql` and
   `podman-newsblur-mongo` running):

   ```sh
   sudo systemctl stop newsblur-setup podman-newsblur-web podman-newsblur-celery podman-newsblur-node podman-newsblur-imageproxy redis-newsblur
   ```

2. Extract the dumps and Redis state:

   ```sh
   sudo borgmatic extract --archive latest --path var/backup/newsblur var/lib/redis-newsblur --destination /
   ```

3. Restore PostgreSQL and MongoDB:

   ```sh
   sudo runuser -u postgres -- pg_restore -c --if-exists -d newsblur /var/backup/newsblur/newsblur.pgdump
   sudo podman exec -i newsblur-mongo mongorestore --port 29019 --archive --gzip --drop < /var/backup/newsblur/mongo.archive.gz
   ```

4. Start Redis and NewsBlur:

   ```sh
   sudo systemctl start redis-newsblur newsblur-setup podman-newsblur-web podman-newsblur-celery podman-newsblur-node podman-newsblur-imageproxy
   ```

### Roundcube

Before each backup run, `roundcube-dump.service` writes `roundcube.pgdump` to
`/var/backup/roundcube/`.

1. Extract the dump:

   ```sh
   sudo borgmatic extract --archive latest --path var/backup/roundcube --destination /
   ```

2. Restore the PostgreSQL database:

   ```sh
   sudo runuser -u postgres -- pg_restore -c --if-exists -d roundcube /var/backup/roundcube/roundcube.pgdump
   ```

## Inspiration and resources

Configurations:

- [NotAShelf/nyx](https://github.com/NotAShelf/nyx)

Structure:

- [mightyiam/dendritic](https://github.com/mightyiam/dendritic)
- [flake-parts](https://flake.parts)
- [vic/import-tree](https://github.com/vic/import-tree)

Tools:

- [Lix](https://lix.systems)
- [home-manager](https://github.com/nix-community/home-manager)
- [nix-darwin](https://github.com/nix-darwin/nix-darwin)
- [nh](https://github.com/nix-community/nh)
- [disko](https://github.com/nix-community/disko)
- [lanzaboote](https://github.com/nix-community/lanzaboote)
- [agenix](https://github.com/ryantm/agenix)
- [age-plugin-yubikey](https://github.com/str4d/age-plugin-yubikey)
- [Stylix](https://github.com/nix-community/stylix)
- [nvf](https://github.com/notashelf/nvf)
- [Monobiome](https://github.com/endofunctorio/monobiome)
