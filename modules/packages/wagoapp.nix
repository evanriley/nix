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
        version = pinVersion ./wagoapp.json;
        src = fetchPin pkgs ./wagoapp.json "appimage";
        contents = pkgs.appimageTools.extract {
          pname = "wagoapp";
          inherit version src;
        };
      in
      {
        packages.wagoapp = pkgs.appimageTools.wrapType2 {
          pname = "wagoapp";
          inherit version src;
          extraInstallCommands = ''
            install -Dm444 ${contents}/WagoApp.desktop \
              $out/share/applications/WagoApp.desktop
            substituteInPlace $out/share/applications/WagoApp.desktop \
              --replace-fail 'Exec=AppRun' 'Exec=wagoapp'
            install -Dm444 ${contents}/WagoApp.png $out/share/pixmaps/WagoApp.png
          '';
          meta = {
            description = "Wago addon and WeakAura manager for World of Warcraft";
            homepage = "https://addons.wago.io/app";
            license = lib.licenses.unfree;
            platforms = [ "x86_64-linux" ];
            mainProgram = "wagoapp";
          };
        };
      }
    );
}
