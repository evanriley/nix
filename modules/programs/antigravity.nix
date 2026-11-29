{
  flake.modules.homeManager.antigravity =
    { pkgs, ... }:
    {
      home.packages = [
        pkgs.antigravity-ide
        pkgs.antigravity-cli
      ];
    };
}
