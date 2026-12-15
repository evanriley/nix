{ inputs, lib, ... }:
{
  imports = [ inputs.flake-parts.flakeModules.modules ];

  config.systems = [
    "x86_64-linux"
    "aarch64-darwin"
  ];

  config.perSystem =
    { system, ... }:
    {
      _module.args.pkgs = import inputs.nixpkgs {
        inherit system;
        config.allowUnfreePredicate =
          package:
          builtins.elem (lib.getName package) [
            "helium"
            "widevine-cdm"
            "tradeskillmaster"
            "wagoapp"
          ];
      };
    };

  options.flake = lib.mkOption {
    type = lib.types.submoduleWith {
      modules = [
        {
          options.lib = lib.mkOption {
            type = lib.types.lazyAttrsOf lib.types.raw;
            default = { };
          };
        }
      ];
    };
  };
}
