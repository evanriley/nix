{ config, ... }:
let
  inherit (config.flake.lib) mkTailscaleServe;
in
{
  flake.modules.nixos.navidrome =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (config.services.navidrome.settings) Address Port;
      tailscaleServe = mkTailscaleServe { inherit config lib pkgs; };
    in
    {
      services.navidrome = {
        enable = true;
        settings = {
          MusicFolder = "/data/Music";
          Plugins.Enabled = false;
        };
      };
      systemd.services.navidrome.unitConfig.RequiresMountsFor = [ "/data" ];

      # HTTPS on the tailnet at https://<host>.<tailnet>.ts.net:<Port>.
      systemd.services.navidrome-tailscale-serve = tailscaleServe {
        unit = "navidrome.service";
        title = "Navidrome";
        port = Port;
        address = Address;
      };

      services.borgmatic.configurations.home = {
        source_directories = [ "/var/lib/navidrome" ];
        sqlite_databases = [
          {
            name = "navidrome";
            path = "/var/lib/navidrome/navidrome.db";
          }
        ];
        exclude_patterns = [
          "sh:/var/lib/navidrome/navidrome.db*"
          "/var/lib/navidrome/cache"
        ];
      };
    };
}
