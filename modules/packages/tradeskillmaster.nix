{ config, ... }:
let
  inherit (config.flake.lib) fetchPin pinVersion;
in
{
  perSystem =
    {
      lib,
      pkgs,
      system,
      ...
    }:
    lib.mkIf (system == "x86_64-linux") (
      let
        version = pinVersion ./tradeskillmaster.json;
        src = fetchPin pkgs ./tradeskillmaster.json "appimage";
        contents = pkgs.appimageTools.extract {
          pname = "tradeskillmaster";
          inherit version src;
        };
      in
      {
        packages.tradeskillmaster = pkgs.appimageTools.wrapType2 {
          pname = "tradeskillmaster";
          inherit version src;
          extraInstallCommands = ''
            install -Dm444 ${contents}/TradeSkillMaster.desktop \
              $out/share/applications/TradeSkillMaster.desktop
            substituteInPlace $out/share/applications/TradeSkillMaster.desktop \
              --replace-fail 'Exec=AppRun' 'Exec=tradeskillmaster'
            mkdir -p $out/share/icons
            cp -r --no-preserve=mode ${contents}/usr/share/icons/hicolor $out/share/icons/hicolor
          '';
          meta = {
            description = "TradeSkillMaster desktop app for World of Warcraft";
            homepage = "https://www.tradeskillmaster.com";
            license = lib.licenses.unfree;
            platforms = [ "x86_64-linux" ];
            mainProgram = "tradeskillmaster";
          };
        };
      }
    );
}
