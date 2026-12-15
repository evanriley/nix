{ config, ... }:
let
  inherit (config.flake.lib) mkScript;
in
{
  flake.modules.homeManager.cinderace =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    {
      home.file.".local/bin/watch-media".source = lib.getExe (
        mkScript pkgs {
          name = "watch-media";
          src = ./_scripts/watch-media;
          runtimeInputs = [
            pkgs.coreutils
            pkgs.findutils
            pkgs.fuzzel
            pkgs.gnused
            config.programs.mpv.finalPackage
          ];
        }
      );

      programs.umbriel.settings.keybinds."Mod+Alt+M" = {
        action = "spawn ${config.home.homeDirectory}/.local/bin/watch-media";
        repeat = false;
      };
    };
}
