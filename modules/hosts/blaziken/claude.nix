{ config, inputs, ... }:
let
  inherit (config.meta) user;
in
{
  flake.modules.nixos.blaziken =
    { lib, pkgs, ... }:
    let
      claude-code = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.claude-code;
    in
    {
      users.users.${user.name} = {
        packages = [ claude-code ];
        linger = true;
      };

      systemd.user.services.claude-remote-control = {
        description = "Claude Code Remote Control";
        wantedBy = [ "default.target" ];
        unitConfig = {
          ConditionUser = user.name;
          ConditionPathExists = "%h/.claude/.credentials.json";
          ConditionPathIsDirectory = "%h/maybe/.git";
        };
        path = [
          "/run/wrappers"
          "/etc/profiles/per-user/${user.name}"
          "/run/current-system/sw"
        ];
        serviceConfig = {
          WorkingDirectory = "%h/maybe";
          ExecStart = "${lib.getExe claude-code} remote-control --spawn worktree";
          Restart = "always";
          RestartSec = 30;
        };
      };
    };
}
