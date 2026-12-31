{ config, ... }:
let
  inherit (config.meta) secrets;
  inherit (config.flake.lib) hardenedServiceConfig;
  bucket = "ci-builder-512119-maybe-ci-cache";
  store = "s3://${bucket}?endpoint=storage.googleapis.com&region=auto&compression=zstd";
  publicKey = "maybe-ci-1:OL1ilQ7u5eRHlhqJfRmrodIRZ4Bp7kk/i7gekhB1Fh4=";
  mainAgent = "buildkite-agent-main";
in
{
  flake.modules.nixos.ci-builder-cache =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.ciBuilder;
      upload = pkgs.writeShellApplication {
        name = "ci-cache-upload";
        runtimeInputs = [
          config.nix.package
          pkgs.jq
        ];
        text = ''
          key=${cfg.runtimeDir}/cache-signing-key
          credentials=${cfg.runtimeDir}/cache-credentials
          if [ ! -s "$key" ] || [ ! -s "$credentials" ]; then
            exit 0
          fi
          if ! features=$(nix derivation show "$DRV_PATH" | jq -r '
            (.derivations // .)[] | (.env.requiredSystemFeatures // "" | split(" "))
              + (.env.__json // "{}" | fromjson | .requiredSystemFeatures // [])
              + (.structuredAttrs.requiredSystemFeatures // []) | join(" ")'); then
            echo "reading the system features of $DRV_PATH failed; not uploading its outputs to the CI cache" >&2
            exit 0
          fi
          case " $features " in
            *" big-parallel "*) ;;
            *) exit 0 ;;
          esac
          read -ra outputs <<<"$OUT_PATHS"
          # GCS rejects the AWS SDK's default request checksums with "Invalid argument".
          if ! AWS_SHARED_CREDENTIALS_FILE=$credentials AWS_EC2_METADATA_DISABLED=true \
            AWS_REQUEST_CHECKSUM_CALCULATION=when_required \
            nix copy --to "${cfg.cacheStore}&secret-key=$key" "''${outputs[@]}"; then
            echo "uploading ''${outputs[*]} to the CI cache failed; publish builds them on blaziken instead" >&2
          fi
        '';
      };
      sccacheStart = pkgs.writeShellApplication {
        name = "ci-sccache-start";
        runtimeInputs = [ pkgs.gawk ];
        text = ''
          read_cred() {
            awk -v key="$1" -F= '
              $1 ~ "^[[:space:]]*" key "[[:space:]]*$" {
                sub(/^[^=]*=/, "")
                gsub(/^[[:space:]]+|[[:space:]]+$/, "")
                print
                exit
              }
            ' "$CREDENTIALS_DIRECTORY/cache-credentials"
          }
          AWS_ACCESS_KEY_ID=$(read_cred aws_access_key_id)
          AWS_SECRET_ACCESS_KEY=$(read_cred aws_secret_access_key)
          if [ -z "$AWS_ACCESS_KEY_ID" ] || [ -z "$AWS_SECRET_ACCESS_KEY" ]; then
            echo "cache-credentials is missing aws_access_key_id or aws_secret_access_key" >&2
            exit 1
          fi
          export HOME=/tmp
          export AWS_ACCESS_KEY_ID
          export AWS_SECRET_ACCESS_KEY
          export AWS_EC2_METADATA_DISABLED=true
          export SCCACHE_BUCKET=${bucket}
          export SCCACHE_ENDPOINT=https://storage.googleapis.com
          export SCCACHE_REGION=auto
          export SCCACHE_S3_KEY_PREFIX=sccache/
          export SCCACHE_S3_USE_SSL=true
          export SCCACHE_IDLE_TIMEOUT=0
          export SCCACHE_NO_DAEMON=1
          export SCCACHE_START_SERVER=1
          export SCCACHE_SERVER_PORT=4226
          if [ -s "$CREDENTIALS_DIRECTORY/agent-name" ]; then
            IFS= read -r agent_name < "$CREDENTIALS_DIRECTORY/agent-name" || true
            agent_name=''${agent_name//[[:space:]]/}
            if [ -n "$agent_name" ]; then
              export SCCACHE_BASEDIRS="/var/lib/buildkite-agent-ci-builder/builds/$agent_name"
            fi
          fi
          export SCCACHE_LOG=warn
          exec ${lib.getExe pkgs.sccache}
        '';
      };
    in
    {
      options.ciBuilder.cacheStore = lib.mkOption {
        type = lib.types.str;
        default = store;
        description = "Binary cache, with at least one query parameter, that receives the closures of big-parallel outputs built here.";
      };

      config = {
        nix.settings.post-build-hook = lib.getExe upload;

        systemd.services.sccache = {
          description = "Shared sccache server backed by the CI GCS bucket";
          unitConfig.ConditionPathExists = "${cfg.runtimeDir}/cache-credentials";
          serviceConfig = hardenedServiceConfig // {
            User = "buildkite-agent-ci-builder";
            Group = "buildkite-agent-ci-builder";
            PrivateTmp = false;
            ReadWritePaths = [
              "/var/lib/buildkite-agent-ci-builder"
              "/tmp"
            ];
            LoadCredential = [
              "cache-credentials:${cfg.runtimeDir}/cache-credentials"
              "agent-name:${cfg.runtimeDir}/agent-name"
            ];
            ExecStart = lib.getExe sccacheStart;
            Restart = "on-failure";
            RestartSec = 5;
            RestrictAddressFamilies = [
              "AF_UNIX"
              "AF_INET"
              "AF_INET6"
            ];
          };
        };
      };
    };

  flake.modules.nixos.blaziken =
    { config, ... }:
    {
      nix.settings = {
        extra-substituters = [ "${store}&priority=50" ];
        extra-trusted-public-keys = [ publicKey ];
        fallback = true;
      };

      # Lix's socket runs each connection in a nix-daemon@ instance; nix-daemon.service never starts.
      systemd.services."nix-daemon@".environment.AWS_SHARED_CREDENTIALS_FILE =
        config.age.secrets.ci-cache-reader.path;

      systemd.services.ci-spot-poller.environment = {
        CI_CACHE_CREDENTIALS_PATH = config.age.secrets.ci-cache-writer.path;
        CI_CACHE_SIGNING_KEY_PATH = config.age.secrets.ci-cache-signing-key.path;
      };

      age.secrets = {
        ci-cache-reader.file = secrets + "/blaziken/ci-cache-reader.age";
        ci-cache-writer = {
          file = secrets + "/blaziken/ci-cache-writer.age";
          owner = mainAgent;
        };
        ci-cache-signing-key = {
          file = secrets + "/blaziken/ci-cache-signing-key.age";
          owner = mainAgent;
        };
      };
    };
}
