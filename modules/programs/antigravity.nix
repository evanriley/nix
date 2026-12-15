{ inputs, ... }:
{
  flake.modules.homeManager.antigravity =
    { lib, pkgs, ... }:
    {
      home.packages = [
        pkgs.antigravity-ide
        pkgs.antigravity-cli
      ]
      ++ lib.optionals pkgs.stdenv.hostPlatform.isLinux [
        inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.antigravity-hub
      ];
    };
}
