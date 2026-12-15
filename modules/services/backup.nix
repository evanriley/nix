{ config, lib, ... }:
let
  inherit (config.meta) user secrets;
  borgbaseHostKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGU0mISTyHBw9tBs6SuhSq8tvNM8m9eifQxM+88TowPO";

  repoOption = {
    options.services.borgmatic.borgbaseRepo = lib.mkOption {
      type = lib.types.str;
      description = "BorgBase repository identifier for this host.";
    };
  };

  secretsAndHostKey =
    { config, ... }:
    let
      inherit (config.networking) hostName;
      repo = config.services.borgmatic.borgbaseRepo;
    in
    {
      age.secrets = {
        borg-passphrase.file = secrets + "/${hostName}/borg-passphrase.age";
        borg-ssh-key.file = secrets + "/${hostName}/borg-ssh-key.age";
      };

      programs.ssh.knownHosts.borgbase = {
        hostNames = [ "${repo}.repo.borgbase.com" ];
        publicKey = borgbaseHostKey;
      };
    };

  settings =
    {
      config,
      lib,
      ssh,
    }:
    let
      inherit (config.networking) hostName;
      repo = config.services.borgmatic.borgbaseRepo;
      secrets = config.age.secrets;
    in
    {
      repositories = [
        {
          path = "ssh://${repo}@${repo}.repo.borgbase.com/./repo";
          label = "borgbase";
        }
      ];
      # Limits pruning to this host.
      archive_name_format = "home-${hostName}-{now:%Y-%m-%dT%H:%M:%S.%f}";
      match_archives = "sh:home-${hostName}-*";

      encryption_passcommand = "cat ${secrets.borg-passphrase.path}";
      ssh_command = lib.concatStringsSep " " [
        "${ssh} -F /dev/null"
        "-i ${secrets.borg-ssh-key.path}"
        "-o IdentitiesOnly=yes"
        "-o BatchMode=yes"
        "-o StrictHostKeyChecking=yes"
        "-o UserKnownHostsFile=/etc/ssh/ssh_known_hosts"
      ];

      compression = "zstd,3";
      exclude_caches = true;
      retries = 3;
      retry_wait = 300;

      keep_daily = 30;
      keep_weekly = 12;
      keep_monthly = 24;
      keep_yearly = 3;
      checks = [
        {
          name = "repository";
          frequency = "1 month";
        }
        {
          name = "archives";
          frequency = "1 month";
        }
      ];

      source_directories = [
        config.users.users.${user.name}.home
        "/etc/ssh/ssh_host_ed25519_key"
        "/etc/ssh/ssh_host_ed25519_key.pub"
      ];
    };
in
{
  flake.modules.nixos.backup =
    { config, lib, ... }:
    let
      home = config.users.users.${user.name}.home;
    in
    {
      imports = [
        repoOption
        secretsAndHostKey
      ];

      services.borgmatic = {
        enable = true;
        configurations.home =
          settings {
            inherit config lib;
            ssh = "ssh";
          }
          // {
            exclude_patterns =
              map (path: "${home}/${path}") [
                ".cache"
                ".npm"
                "Downloads"
                ".local/share/Trash"
                ".config/discord/Cache"
                ".config/discord/Code Cache"
                ".config/discord/GPUCache"
              ]
              ++ [ "sh:${home}/.var/app/*/cache" ];
          };
      };

      systemd.services.borgmatic.serviceConfig = {
        # The upstream unit loads an encrypted credential for the passphrase; agenix provides it instead.
        LoadCredentialEncrypted = "";
        TimeoutStartSec = "12h";
      };
      systemd.services.borgmatic.restartIfChanged = false;

      systemd.timers.borgmatic.timerConfig = {
        OnCalendar = [
          ""
          "*-*-* 13:00:00"
        ];
        RandomizedDelaySec = lib.mkForce "15m";
        Persistent = true;
      };
    };

  flake.modules.darwin.backup =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      home = config.users.users.${user.name}.home;
      settingsFormat = pkgs.formats.yaml { };
      # Holds the Full Disk Access grant: it must spawn borgmatic (not exec) and stay
      # byte-identical across toolchain updates, or the grant is lost.
      launcher = pkgs.runCommandCC "borgmatic-launcher" { } ''
        mkdir -p $out/bin
        $CC -O2 -o $out/bin/borgmatic-launcher ${./_backup/launcher.c}
      '';
      launcherPath = "/usr/local/libexec/borgmatic-launcher";
      launcherHash = builtins.hashFile "sha256" ./_backup/launcher.c;
      launcherHashPath = "/usr/local/libexec/borgmatic-launcher.sha256";
    in
    {
      imports = [
        repoOption
        secretsAndHostKey
      ];

      # nix-darwin has no borgmatic module; the same option as on NixOS lets hosts
      # and modules add their own sources and excludes.
      options.services.borgmatic.configurations.home = lib.mkOption {
        type = settingsFormat.type;
        default = { };
        description = "borgmatic configuration written to /etc/borgmatic/config.yaml.";
      };

      config = {
        services.borgmatic.configurations.home =
          settings {
            inherit config lib;
            ssh = "/usr/bin/ssh";
          }
          // {
            local_path = lib.getExe' pkgs.borgbackup "borg";
            borg_exit_codes = [
              {
                code = 104;
                treat_as = "warning";
              }
            ];
            exclude_patterns =
              map (path: "${home}/${path}") [
                ".cache"
                ".npm"
                ".Trash"
                "Downloads"
                "Applications/Home Manager Apps"
                "Library/Caches"
                "Library/Logs"
                "Library/Developer"
                "Library/Metadata/CoreSpotlight"
                "Library/Application Support/com.apple.wallpaper/aerials"
                "Library/Application Support/discord/Cache"
                "Library/Application Support/discord/Code Cache"
                "Library/Application Support/discord/GPUCache"
              ]
              ++ [
                "sh:${home}/Library/Containers/*/Data/Library/Caches"
                "sh:${home}/Library/Group Containers/*/Library/Caches"
                "sh:${home}/Library/Group Containers/*/Caches"
              ];
          };

        environment.systemPackages = [ pkgs.borgmatic ];
        environment.etc."borgmatic/config.yaml".source =
          settingsFormat.generate "borgmatic.yaml" config.services.borgmatic.configurations.home;

        system.activationScripts.postActivation.text = ''
          if [ ! -x ${launcherPath} ] || [ "$(cat ${launcherHashPath} 2>/dev/null || true)" != "${launcherHash}" ]; then
            mkdir -p ${dirOf launcherPath}
            install -m 0755 ${launcher}/bin/borgmatic-launcher ${launcherPath}
            printf '%s\n' "${launcherHash}" > ${launcherHashPath}
          fi
        '';

        launchd.daemons.borgmatic.serviceConfig = {
          ProgramArguments = [
            launcherPath
            "--verbosity"
            "1"
          ];
          StartCalendarInterval = [
            {
              Hour = 20;
              Minute = 0;
            }
          ];
          StandardOutPath = "/var/log/borgmatic.log";
          StandardErrorPath = "/var/log/borgmatic.log";
          ProcessType = "Background";
          LowPriorityIO = true;
        };
      };
    };
}
