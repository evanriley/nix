{ config, ... }:
let
  inherit (config.flake.lib) fetchPin pinVersion;
  pin = ./rift.json;
in
{
  perSystem =
    {
      lib,
      pkgs,
      system,
      ...
    }:
    lib.mkIf (system == "aarch64-darwin") {
      packages.rift = pkgs.stdenvNoCC.mkDerivation {
        pname = "rift";
        version = pinVersion pin;

        src = fetchPin pkgs pin "app";
        sourceRoot = ".";

        dontBuild = true;
        dontConfigure = true;
        # Rift.app and rift-cli are self-signed; fixup would strip or patch them and break the signatures.
        dontFixup = true;

        installPhase = ''
          runHook preInstall

          mkdir -p $out/Applications $out/bin
          cp -a Rift.app $out/Applications/Rift.app
          install -m755 rift-cli $out/bin/rift-cli
          ln -s $out/Applications/Rift.app/Contents/MacOS/rift $out/bin/rift

          runHook postInstall
        '';

        meta = {
          description = "Tiling window manager for macOS";
          homepage = "https://github.com/acsandmann/rift";
          license = lib.licenses.asl20;
          mainProgram = "rift-cli";
          platforms = [ "aarch64-darwin" ];
          sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
        };
      };
    };
}
