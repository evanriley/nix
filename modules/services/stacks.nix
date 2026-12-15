{ config, ... }:
let
  inherit (config.flake.lib) mkPodmanNetwork mkTailscaleServe;
in
{
  flake.modules.nixos.stacks =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      address = "127.0.0.1";
      id = 7788;
      ports = {
        stacks = 7788;
      };
      network = "stacks";
      podmanNetwork = mkPodmanNetwork { inherit config lib network; };
      tailscaleServe = mkTailscaleServe { inherit config lib pkgs; };
      publish = name: "${address}:${toString ports.${name}}:${toString ports.${name}}";
    in
    {
      users.groups.stacks.gid = id;
      users.users.stacks = {
        isSystemUser = true;
        uid = id;
        group = "stacks";
      };

      virtualisation.oci-containers = {
        backend = "podman";
        containers = {
          stacks = {
            image = "docker.io/zelest/stacks:v1.3.0@sha256:596d02602f80cef566b61b8abd3c1eee2bc6110c1a39b96401704d20cff71667";
            user = "${toString id}:${toString id}";
            networks = [ network ];
            ports = [ (publish "stacks") ];
            volumes = [
              "/var/lib/stacks/config:/opt/stacks/config"
              "/var/lib/stacks/logs:/opt/stacks/logs"
              "/var/lib/stacks/cache:/opt/stacks/cache"
              "/data/Downloads/stacks:/opt/stacks/download"
            ];
            environment = {
              TZ = config.time.timeZone;
              SOLVERR_URL = "http://flaresolverr:8191";
            };
            extraOptions = [
              "--stop-timeout=15"
              "--umask=0002"
            ];
          };
          flaresolverr = {
            image = "ghcr.io/flaresolverr/flaresolverr:v3.5.2@sha256:c80ae007ce2ccdcd217a12426e4f039ef763ff90738c808d38810c3e59323767";
            networks = [ network ];
            environment.TZ = config.time.timeZone;
          };
        };
      };

      systemd.tmpfiles.rules = [
        "d /var/lib/stacks 0750 stacks stacks -"
        "d /var/lib/stacks/config 0750 stacks stacks -"
        "d /var/lib/stacks/logs 0750 stacks stacks -"
        "d /var/lib/stacks/cache 0750 stacks stacks -"
        "d /data/Downloads/stacks 2775 stacks media -"
      ];

      systemd.services = {
        "podman-network-${network}" = podmanNetwork.service;

        podman-stacks = podmanNetwork.depend // {
          after = podmanNetwork.depend.after ++ [ "podman-flaresolverr.service" ];
          unitConfig.RequiresMountsFor = [ "/data" ];
        };
        podman-flaresolverr = podmanNetwork.depend // {
          serviceConfig = {
            MemoryMax = "2G";
            TasksMax = 256;
          };
        };

        stacks-tailscale-serve = tailscaleServe {
          unit = "podman-stacks.service";
          title = "Stacks";
          port = ports.stacks;
          inherit address;
        };
      };

      services.borgmatic.configurations.home = {
        source_directories = [ "/var/lib/stacks" ];
        exclude_patterns = [
          "/var/lib/stacks/logs"
          "/var/lib/stacks/cache"
        ];
      };
    };
}
