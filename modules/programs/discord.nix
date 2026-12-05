{ config, ... }:
let
  inherit (config.flake.lib) sessionService;
in
{
  flake.modules.homeManager.discord =
    { lib, pkgs, ... }:
    let
      discord =
        if pkgs.stdenv.hostPlatform.isLinux then
          pkgs.discord.override {
            unwrappedDiscord = pkgs.discord.unwrappedDiscord.overrideAttrs (old: {
              nativeBuildInputs = old.nativeBuildInputs ++ [ pkgs.jq ];
              postInstall = (old.postInstall or "") + ''
                for app in $out/opt/*/; do
                  jq --arg root "''${app}modules" '. + { disableUpdater: true, localModulesRoot: $root }' \
                    "$app/resources/build_info.json" > build_info.json
                  install -m444 build_info.json "$app/resources/build_info.json"
                done
              '';
            });
          }
        else
          pkgs.discord;
    in
    {
      home.packages = [ discord ];

      systemd.user.services.discord = lib.mkIf pkgs.stdenv.hostPlatform.isLinux (sessionService {
        description = "Discord";
        exec = lib.getExe discord;
      });
    };
}
