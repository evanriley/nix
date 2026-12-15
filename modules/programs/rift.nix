{ config, inputs, ... }:
let
  inherit (config.flake.lib) mkScript;
in
{
  flake.modules.homeManager.rift =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      terminal = mkScript pkgs {
        name = "new-terminal";
        src = ./_rift/new-terminal;
      };

      directions = {
        H = "left";
        J = "down";
        K = "up";
        L = "right";
      };

      workspaces = [
        "web"
        "social"
        "game"
        "work"
        "system"
        "extra"
        "secret"
      ];
      workspaceCount = 9;
      workspaceNames = workspaces ++ map toString (lib.range (lib.length workspaces + 1) workspaceCount);

      moveWindowTo = workspace: {
        move_window_to_workspace = {
          inherit workspace;
          follow = true;
        };
      };

      directionBinds = lib.listToAttrs (
        lib.concatLists (
          lib.mapAttrsToList (key: direction: [
            (lib.nameValuePair "Alt + ${key}" { move_focus = direction; })
            (lib.nameValuePair "Alt + Shift + ${key}" { move_node = direction; })
            (lib.nameValuePair "Alt + Ctrl + ${key}" { focus_display = direction; })
            (lib.nameValuePair "Alt + Ctrl + Shift + ${key}" {
              move_window_to_display.selector = direction;
            })
          ]) directions
        )
      );

      workspaceBinds = lib.listToAttrs (
        lib.concatLists (
          lib.imap1 (
            index: _:
            let
              key = toString index;
            in
            [
              (lib.nameValuePair "Alt + ${key}" { switch_to_workspace = index - 1; })
              (lib.nameValuePair "Alt + Shift + ${key}" (moveWindowTo (index - 1)))
            ]
          ) workspaceNames
        )
      );
    in
    {
      home.packages = [ inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.rift ];

      launchd.agents.rift = {
        enable = true;
        config = {
          ProgramArguments = [
            "${config.home.homeDirectory}/Applications/Home Manager Apps/Rift.app/Contents/MacOS/rift"
          ];
          RunAtLoad = true;
          KeepAlive.SuccessfulExit = false;
          ProcessType = "Interactive";
        };
      };

      xdg.configFile."rift/config.toml".source = (pkgs.formats.toml { }).generate "rift-config.toml" {
        settings = {
          animate = true;
          animation_duration = 0.18;
          focus_follows_mouse = true;
          mouse_follows_focus = true;
          mouse_hides_on_focus = false;
          hot_reload = true;

          layout = {
            mode = "scrolling";
            gaps = {
              outer = {
                top = 0;
                left = 0;
                bottom = 0;
                right = 0;
              };
              inner = {
                horizontal = 6;
                vertical = 6;
              };
            };
            scrolling = {
              column_width_ratio = 1.0;
              preset_column_widths = [
                0.25
                0.5
                1.0
              ];
              min_column_width_ratio = 0.25;
              max_column_width_ratio = 1.0;
              alignment = "left";
              focus_navigation_style = "niri";
            };
          };

          ui = {
            mission_control.enabled = true;
            menu_bar = {
              enabled = true;
              display_style = "label";
            };
          };

          drag_drop.modifier = "alt";
        };

        virtual_workspaces = {
          mode = "per_display";
          default_workspace_count = workspaceCount;
          workspace_auto_back_and_forth = true;
          workspace_names = workspaceNames;
          workspace_rules = [
            {
              workspace = "web";
              layout = "bsp";
            }
          ];
          app_rules = [
            {
              app_id = "org.mozilla.firefox";
              workspace = "web";
            }
            {
              app_id = "net.imput.helium";
              workspace = "web";
            }
            {
              app_id = "com.hnc.Discord";
              workspace = "social";
            }
            {
              app_id = "io.mpv";
              floating = true;
            }
            {
              app_id = "com.colliderli.iina";
              floating = true;
            }
          ];
        };

        keys = {
          "Alt + Return".exec = [ (lib.getExe terminal) ];
          "Alt + E".exec = [
            "/usr/bin/open"
            config.home.homeDirectory
          ];
          "Alt + Q" = "close_window";

          "Alt + U" = "next_workspace";
          "Alt + PageDown" = "next_workspace";
          "Alt + I" = "prev_workspace";
          "Alt + PageUp" = "prev_workspace";
          "Alt + Shift + U" = moveWindowTo "next";
          "Alt + Shift + PageDown" = moveWindowTo "next";
          "Alt + Shift + I" = moveWindowTo "prev";
          "Alt + Shift + PageUp" = moveWindowTo "prev";
          "Alt + Tab" = "switch_to_last_workspace";

          "Alt + BracketLeft".consume_or_expel_window = "left";
          "Alt + BracketRight".consume_or_expel_window = "right";

          "Alt + R" = "switch_preset_column_width";
          "Alt + Shift + R".switch_preset_column_width.backwards = true;

          "Alt + Minus".resize_window_shrink = "horizontal";
          "Alt + Equal".resize_window_grow = "horizontal";
          "Alt + Shift + Minus".resize_window_shrink = "vertical";
          "Alt + Shift + Equal".resize_window_grow = "vertical";

          "Alt + F" = "toggle_fullscreen_within_gaps";
          "Alt + Shift + F" = "toggle_fullscreen";
          "Alt + C" = "center_selection";
          "Alt + V" = "toggle_window_floating";
          "Alt + Shift + V" = "toggle_focus_floating";
          "Alt + O" = "show_mission_control_all";
        }
        // directionBinds
        // workspaceBinds;
      };
    };
}
