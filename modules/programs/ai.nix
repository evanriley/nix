{ config, inputs, ... }:
let
  inherit (config.flake.lib) mkScript;
  inherit (config.meta) user secrets;
  anthropicKey = {
    file = secrets + "/anthropic-key.age";
    owner = user.name;
  };
  agentScripts = pkgs: {
    agent-notify = mkScript pkgs {
      name = "agent-notify";
      src = ./_ai/agent-notify;
      runtimeInputs = [ pkgs.jq ] ++ pkgs.lib.optional pkgs.stdenv.hostPlatform.isLinux pkgs.libnotify;
    };
    agent-no-kill = mkScript pkgs {
      name = "agent-no-kill";
      src = ./_ai/agent-no-kill;
      runtimeInputs = [ pkgs.jq ];
    };
    agent-format = mkScript pkgs {
      name = "agent-format";
      src = ./_ai/agent-format;
      runtimeInputs = [
        pkgs.jq
        pkgs.nixfmt
      ];
    };
  };
in
{
  flake.modules.nixos.ai.age.secrets = {
    anthropic-key = anthropicKey;
  };

  flake.modules.darwin.ai.age.secrets = {
    anthropic-key = anthropicKey;
  };

  flake.modules.homeManager.ai =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (config.dotfiles) link;
      skills = lib.mapAttrs (name: _: link "config/ai/skills/${name}") (
        lib.filterAttrs (_: type: type == "directory") (
          builtins.readDir (inputs.self + "/home/config/ai/skills")
        )
      );
      mergeClaudeSettings = mkScript pkgs {
        name = "merge-claude-settings";
        src = ./_ai/merge-claude-settings;
        runtimeInputs = [ pkgs.jq ];
      };
      mergeSettings =
        {
          directory,
          managed,
          label,
        }:
        ''
          settings="${directory}/settings.json"
          managed=${managed}
          [ -L "$settings" ] && run rm "$settings"
          ownership="${directory}/.managed-settings.json"
          current=$(mktemp)
          previous=$(mktemp)
          [ -f "$settings" ] && cat "$settings" >"$current" || printf '{}\n' >"$current"
          [ -f "$ownership" ] && cat "$ownership" >"$previous" || cat "$managed" >"$previous"
          merged=$(${lib.getExe mergeClaudeSettings} "$current" "$previous" "$managed") || {
            errorEcho "Failed to merge $managed into $settings for ${label}; expected valid JSON in both. Fix or remove $settings, then switch again."
            rm -f "$current" "$previous"
            exit 1
          }
          rm -f "$current" "$previous"
          run mkdir -p "${directory}"
          # macOS install cannot copy from /dev/stdin.
          tmp=$(mktemp)
          printf '%s\n' "$merged" >"$tmp"
          run install -m 600 "$tmp" "$settings"
          run install -m 600 "$managed" "$ownership"
          rm -f "$tmp"
        '';
      # Per skill, because claude.ai keeps its synced skills in ~/.claude/skills.
      linkSkills =
        dir:
        lib.mapAttrs' (name: source: {
          name = "${dir}/${name}";
          value = { inherit source; };
        }) skills;
    in
    {
      dotfiles.config = [ "ai" ];

      home.packages = lib.attrValues (agentScripts pkgs);

      home.file = {
        ".claude/CLAUDE.md".source = link "config/ai/AGENTS.md";
        ".claude/agents".source = link "config/ai/claude/agents";
      }
      // linkSkills ".claude/skills"
      // linkSkills ".agents/skills";

      # Claude Code refuses to save settings through a symlink, so settings.json is
      # a real file: the keys from the repository win, the rest is Claude Code's.
      home.activation.claudeSettings = lib.hm.dag.entryAfter [ "linkGeneration" ] (mergeSettings {
        directory = "$HOME/.claude";
        managed = ../../home/config/ai/claude/settings.json;
        label = "claude";
      });
    };

  perSystem =
    { pkgs, ... }:
    {
      checks.ai-config =
        pkgs.runCommand "ai-config-check"
          {
            nativeBuildInputs = [
              pkgs.bash
              pkgs.jq
              pkgs.python3
            ];
          }
          ''
            ${pkgs.bash}/bin/bash ${./_ai/test-ai} \
              ${../../home/config/ai/claude/agents} \
              ${./_ai/agent-no-kill} \
              ${./_ai/agent-format} \
              ${./_ai/merge-claude-settings}
            touch $out
          '';
    };
}
