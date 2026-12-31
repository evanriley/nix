{ config, ... }:
let
  inherit (config.meta) domain;
in
{
  flake.modules.nixos.blaziken =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      stateDir = "/var/lib/musicbrainz";
      address = "127.0.0.1";
      port = 5000;
      host = "musicbrainz.${domain}";
      tokenFile = "${stateDir}/secrets/metabrainz_access_token";

      images = {
        db = "docker.io/metabrainz/musicbrainz-docker-db:18-build0@sha256:15809586e1a1ebd89c328bb680ea164b0e6a1d0a2c3ef6db7934d88062e34fc8";
        web = "docker.io/metabrainz/musicbrainz-docker-musicbrainz:v-2026-12-03.0-build0@sha256:65dd4bfb77195688fc57cb73a53dad93d32bfa00de32ede74b48620e4bb1f3de";
        search = "docker.io/metabrainz/mb-solr:4.1.0@sha256:d1ddb06f3b3b5e113a8aa8780c4f899b7e1233d1c3c475643b4fbeb907fbd381";
        valkey = "docker.io/valkey/valkey:9-alpine@sha256:63acba13b60aa26caba528dd1db935fc635607daf043cd49f76162187059784c";
      };

      podman = lib.getExe config.virtualisation.podman.package;
      afterNetwork = {
        requires = [ "podman-network-musicbrainz.service" ];
        after = [ "podman-network-musicbrainz.service" ];
      };
      dbEnv = {
        POSTGRES_USER = "musicbrainz";
        POSTGRES_PASSWORD = "musicbrainz";
      };
    in
    {
      networking.firewall.interfaces.podman-mb = {
        allowedTCPPorts = [ 53 ];
        allowedUDPPorts = [ 53 ];
      };

      systemd.tmpfiles.rules = [
        "d ${stateDir} 0755 root root -"
        "d ${stateDir}/pgdata 0755 root root -"
        "d ${stateDir}/dbdump 0755 root root -"
        "d ${stateDir}/solrdata 0755 8983 8983 -"
        "d ${stateDir}/solrdump 0755 8983 8983 -"
        "d ${stateDir}/secrets 0700 root root -"
        "f ${tokenFile} 0600 root root -"
      ];

      deployState.exempt = {
        "${stateDir}/pgdata" =
          "reproducible public MusicBrainz mirror database, rebuilt via musicbrainz-bootstrap";
        "${stateDir}/dbdump" = "transient MusicBrainz database dump archives fetched during bootstrap";
        "${stateDir}/solrdata" =
          "reproducible MusicBrainz Solr search index, rebuilt from MetaBrainz archives";
        "${stateDir}/solrdump" =
          "transient Solr backup archives fetched during bootstrap or weekly refresh";
        "${tokenFile}" = "operator-provided MetaBrainz replication token; no service migrates it";
      };

      virtualisation.oci-containers = {
        backend = "podman";
        containers = {
          musicbrainz-db = {
            image = images.db;
            cmd = [
              "postgres"
              "-c"
              "shared_buffers=2048MB"
              "-c"
              "work_mem=64MB"
              "-c"
              "maintenance_work_mem=1024MB"
            ];
            environment = dbEnv;
            volumes = [ "${stateDir}/pgdata:/var/lib/postgresql" ];
            extraOptions = [
              "--network=musicbrainz"
              "--network-alias=db"
              "--shm-size=2g"
            ];
          };
          musicbrainz-valkey = {
            image = images.valkey;
            extraOptions = [
              "--network=musicbrainz"
              "--network-alias=valkey"
            ];
          };
          musicbrainz-search = {
            image = images.search;
            environment = {
              SOLR_HEAP = "4g";
              LOG4J_FORMAT_MSG_NO_LOOKUPS = "true";
            };
            volumes = [
              "${stateDir}/dbdump:/media/dbdump:ro"
              "${stateDir}/solrdata:/var/solr"
              "${stateDir}/solrdump:/var/cache/musicbrainz/solr-backups"
            ];
            extraOptions = [
              "--network=musicbrainz"
              "--network-alias=search"
            ];
          };
          musicbrainz-web = {
            image = images.web;
            ports = [ "${address}:${toString port}:5000" ];
            environment = dbEnv // {
              MUSICBRAINZ_BASE_DOWNLOAD_URL = "https://data.metabrainz.org/pub/musicbrainz";
              MUSICBRAINZ_SERVER_PROCESSES = "4";
              MUSICBRAINZ_USE_PROXY = "1";
              MUSICBRAINZ_WEB_SERVER_HOST = host;
              MUSICBRAINZ_WEB_SERVER_PORT = "443";
            };
            volumes = [
              "${stateDir}/dbdump:/media/dbdump"
              "${stateDir}/solrdump:/var/cache/musicbrainz/solr-backups:ro"
              "${tokenFile}:/run/secrets/metabrainz_access_token:ro"
            ];
            dependsOn = [
              "musicbrainz-db"
              "musicbrainz-search"
              "musicbrainz-valkey"
            ];
            extraOptions = [
              "--network=musicbrainz"
              "--network-alias=musicbrainz"
            ];
          };
        };
      };

      systemd.services = {
        podman-network-musicbrainz = {
          description = "Create the Podman bridge network for MusicBrainz";
          wantedBy = [ "multi-user.target" ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
          };
          script = ''
            if ! ${podman} network exists musicbrainz; then
              ${podman} network create \
                --driver bridge \
                --interface-name podman-mb \
                --subnet 10.89.11.0/24 \
                --gateway 10.89.11.1 \
                musicbrainz
            fi
          '';
        };
        podman-musicbrainz-db = afterNetwork;
        podman-musicbrainz-valkey = afterNetwork;
        podman-musicbrainz-search = afterNetwork;
        podman-musicbrainz-web = afterNetwork;

        musicbrainz-replicate = {
          description = "Replicate updates into the local MusicBrainz mirror";
          requires = [ "podman-musicbrainz-web.service" ];
          after = [ "podman-musicbrainz-web.service" ];
          serviceConfig.Type = "oneshot";
          script = ''
            if [ ! -s ${tokenFile} ]; then
              echo "Skipping MusicBrainz replication: ${tokenFile} is empty."
              exit 0
            fi
            exec ${podman} exec musicbrainz-web /usr/local/bin/replication.sh
          '';
        };

        musicbrainz-search-refresh = {
          description = "Refresh pre-built Solr search indexes for MusicBrainz";
          requires = [ "podman-musicbrainz-search.service" ];
          after = [ "podman-musicbrainz-search.service" ];
          serviceConfig.Type = "oneshot";
          script = ''
            exec ${podman} exec musicbrainz-search sh -ec \
              'fetch-backup-archives && load-backup-archives && remove-backup-archives'
          '';
        };
      };

      systemd.timers = {
        musicbrainz-replicate = {
          description = "Hourly MusicBrainz replication";
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnCalendar = "hourly";
            Persistent = true;
          };
        };
        musicbrainz-search-refresh = {
          description = "Weekly MusicBrainz Solr index refresh";
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnCalendar = "Sun *-*-* 04:00:00";
            Persistent = true;
          };
        };
      };

      environment.systemPackages = [
        (pkgs.writeShellApplication {
          name = "musicbrainz-bootstrap";
          runtimeInputs = [ config.virtualisation.podman.package ];
          text = ''
            echo "Fetching and importing MusicBrainz database..."
            podman exec musicbrainz-web createdb.sh -fetch
            echo "Fetching and loading Solr search indexes..."
            podman exec musicbrainz-search sh -ec \
              'fetch-backup-archives && load-backup-archives && remove-backup-archives'
          '';
        })
      ];

      services.nginx.virtualHosts.${host} = {
        forceSSL = true;
        useACMEHost = domain;
        locations."/" = {
          proxyPass = "http://${address}:${toString port}";
          recommendedProxySettings = true;
          extraConfig = ''
            allow 100.64.0.0/10;
            allow fd7a:115c:a1e0::/48;
            allow 127.0.0.1;
            allow ::1;
            deny all;
          '';
        };
      };
    };
}
