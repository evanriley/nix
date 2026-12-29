{ config, inputs, ... }:
let
  inherit (config.flake.lib) monobiome;
  inherit (config.meta) location;

  berkeleyMono =
    pkgs:
    pkgs.runCommand "berkeley-mono" { } ''
      install -Dm644 ${inputs.berkeley-mono}/fonts/*.ttf -t $out/share/fonts/truetype
    '';
in
{
  flake.lib = { inherit berkeleyMono; };

  # Hand-written configs in home/config include the generated files under
  # ~/.config/theme instead of carrying colors themselves.
  flake.modules.homeManager.theme =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      isLinux = pkgs.stdenv.hostPlatform.isLinux;
      monospace = config.theme.fonts.monospace.name;
      themeDir = "${config.xdg.configHome}/theme";

      footColors =
        name: q:
        let
          slots = lib.imap0 (
            index: color:
            if index < 8 then "regular${toString index}=${color}" else "bright${toString (index - 8)}=${color}"
          ) (monobiome.ansi q);
        in
        ''
          [colors-${name}]
          foreground=${q.fg_max}
          background=${q.bg}
          selection-foreground=${q.fg_bright}
          selection-background=${q.bg_alt}
          urls=${q.blue}
          cursor=${q.bg_alt} ${q.fg_bright}
          ${lib.concatStringsSep "\n" slots}
        '';

      noctaliaPalette =
        q:
        let
          ansi = map (color: "#${color}") (monobiome.ansi q);
          names = [
            "black"
            "red"
            "green"
            "yellow"
            "blue"
            "magenta"
            "cyan"
            "white"
          ];
          slots =
            offset:
            lib.listToAttrs (
              lib.imap0 (index: name: lib.nameValuePair name (lib.elemAt ansi (index + offset))) names
            );
        in
        {
          mPrimary = "#${q.blue}";
          mOnPrimary = "#${q.bg}";
          mSecondary = "#${q.orange}";
          mOnSecondary = "#${q.bg}";
          mTertiary = "#${q.green}";
          mOnTertiary = "#${q.bg}";
          mError = "#${q.red}";
          mOnError = "#${q.bg}";
          mSurface = "#${q.bg}";
          mOnSurface = "#${q.fg_max}";
          mSurfaceVariant = "#${q.bg_alt}";
          mOnSurfaceVariant = "#${q.fg}";
          mOutline = "#${q.border}";
          mShadow = "#${q.bg}";
          mHover = "#${q.selection}";
          mOnHover = "#${q.fg_max}";
          terminal = {
            background = "#${q.bg}";
            foreground = "#${q.fg_max}";
            cursor = "#${q.fg_bright}";
            cursorText = "#${q.bg_alt}";
            selectionBg = "#${q.bg_alt}";
            selectionFg = "#${q.fg_bright}";
            normal = slots 0;
            bright = slots 8;
          };
        };

      themeDirFor =
        mode:
        let
          p = monobiome.${mode};
          file = name: content: {
            inherit name;
            path = pkgs.writeText "theme-${mode}-${name}" content;
          };
        in
        pkgs.linkFarm "theme-${mode}" (
          [
            (file "mode" "${mode}\n")
            (file "tmux.conf" ''
              set -g @theme-bg '#${p.bg}'
              set -g @theme-bg-alt '#${p.bg_alt}'
              set -g @theme-selection '#${p.selection}'
              set -g @theme-border '#${p.border}'
              set -g @theme-muted '#${p.muted}'
              set -g @theme-fg '#${p.fg_max}'
              set -g @theme-blue '#${p.blue}'
              set -g @theme-red '#${p.red}'
            '')
            (file "fzf.fish" ''
              set -gx FZF_DEFAULT_OPTS     '--color=fg:#${p.fg_max},bg:#${p.bg},hl:#${p.red}'     '--color=fg+:#${p.fg_max},bg+:#${p.selection},hl+:#${p.red_bright}'     '--color=info:#${p.yellow},prompt:#${p.green},pointer:#${p.blue}'     '--color=marker:#${p.green},spinner:#${p.yellow},header:#${p.blue}'
            '')
            (file "delta.gitconfig" ''
              [delta]
                  dark = ${lib.boolToString (mode == "dark")}
                  light = ${lib.boolToString (mode == "light")}
                  syntax-theme = none
                  file-style = bold "#${p.blue}"
                  file-decoration-style = "#${p.border}" ul
                  hunk-header-style = file line-number syntax
                  hunk-header-file-style = "#${p.fg}"
                  hunk-header-line-number-style = "#${p.orange}"
                  hunk-header-decoration-style = "#${p.border}" box
                  commit-style = raw
                  commit-decoration-style = "#${p.border}" box
                  zero-style = "#${p.fg_max}"
                  plus-style = "#${p.green}"
                  plus-emph-style = "#${p.green_bright}" bold
                  minus-style = "#${p.red}"
                  minus-emph-style = "#${p.red_bright}" bold
                  line-numbers = true
                  line-numbers-zero-style = "#${p.muted}"
                  line-numbers-minus-style = "#${p.red}"
                  line-numbers-plus-style = "#${p.green}"
                  whitespace-error-style = "#${p.bg}" "#${p.red}"
                  blame-palette = "#${p.bg} #${p.bg_alt} #${p.selection} #${p.border}"
            '')
            (file "mpv.conf" ''
              osd-font='${monospace}'
              osd-color='#${p.fg_max}'
              osd-border-color='#${p.bg}'
              osd-shadow-color='#${p.bg}'
            '')
            (file "btop.theme" ''
              theme[main_bg]="#${p.bg}"
              theme[main_fg]="#${p.fg_max}"
              theme[title]="#${p.blue}"
              theme[hi_fg]="#${p.red_bright}"
              theme[selected_bg]="#${p.selection}"
              theme[selected_fg]="#${p.fg_max}"
              theme[inactive_fg]="#${p.muted}"
              theme[graph_text]="#${p.fg_dim}"
              theme[meter_bg]="#${p.selection}"
              theme[followed_bg]="#${p.selection}"
              theme[followed_fg]="#${p.fg_max}"
              theme[proc_misc]="#${p.blue_bright}"
              theme[cpu_box]="#${p.border}"
              theme[mem_box]="#${p.border}"
              theme[net_box]="#${p.border}"
              theme[proc_box]="#${p.border}"
              theme[div_line]="#${p.border}"
              theme[temp_start]="#${p.green}"
              theme[temp_mid]="#${p.yellow}"
              theme[temp_end]="#${p.red}"
              theme[cpu_start]="#${p.green}"
              theme[cpu_mid]="#${p.yellow}"
              theme[cpu_end]="#${p.red}"
              theme[free_start]="#${p.green}"
              theme[free_mid]="#${p.blue}"
              theme[free_end]="#${p.blue_bright}"
              theme[cached_start]="#${p.fg_dim}"
              theme[cached_mid]="#${p.orange}"
              theme[cached_end]="#${p.orange_bright}"
              theme[available_start]="#${p.green}"
              theme[available_mid]="#${p.blue}"
              theme[available_end]="#${p.blue_bright}"
              theme[used_start]="#${p.green}"
              theme[used_mid]="#${p.yellow}"
              theme[used_end]="#${p.red}"
              theme[download_start]="#${p.green}"
              theme[download_mid]="#${p.blue}"
              theme[download_end]="#${p.blue_bright}"
              theme[upload_start]="#${p.orange}"
              theme[upload_mid]="#${p.red}"
              theme[upload_end]="#${p.red_bright}"
              theme[process_start]="#${p.green}"
              theme[process_mid]="#${p.yellow}"
              theme[process_end]="#${p.red}"
            '')
          ]
          ++ lib.optionals isLinux [
            (file "zathurarc" ''
              set default-bg "#${p.bg}"
              set default-fg "#${p.fg_max}"
              set statusbar-bg "#${p.bg_alt}"
              set statusbar-fg "#${p.fg_max}"
              set inputbar-bg "#${p.bg_alt}"
              set inputbar-fg "#${p.fg_max}"
              set completion-bg "#${p.bg}"
              set completion-fg "#${p.fg_max}"
              set completion-group-bg "#${p.bg_alt}"
              set completion-group-fg "#${p.muted}"
              set completion-highlight-bg "#${p.selection}"
              set completion-highlight-fg "#${p.fg_max}"
              set notification-bg "#${p.bg_alt}"
              set notification-fg "#${p.fg_max}"
              set notification-error-bg "#${p.bg_alt}"
              set notification-error-fg "#${p.red}"
              set notification-warning-bg "#${p.bg_alt}"
              set notification-warning-fg "#${p.yellow}"
              set index-bg "#${p.bg}"
              set index-fg "#${p.fg_max}"
              set index-active-bg "#${p.selection}"
              set index-active-fg "#${p.fg_max}"
              set highlight-color "#${p.selection}"
              set highlight-active-color "#${p.yellow}"
              set highlight-fg "#${p.fg_max}"
              set render-loading-bg "#${p.bg}"
              set render-loading-fg "#${p.fg_max}"
              set signature-error-color "#${p.red}"
              set signature-warning-color "#${p.yellow}"
              set signature-success-color "#${p.green}"
              set recolor ${lib.boolToString (mode == "dark")}
              set recolor-darkcolor "#${p.fg_max}"
              set recolor-lightcolor "#${p.bg}"
              set recolor-keephue true
              set recolor-adjust-lightness true
              set recolor-reverse-video true
            '')
            (file "rmpc.ron" ''
              #![enable(implicit_some)]
              #![enable(unwrap_newtypes)]
              #![enable(unwrap_variant_newtypes)]
              (
                  background_color: "#${p.bg}",
                  header_background_color: "#${p.bg}",
                  modal_background_color: "#${p.bg_alt}",
                  text_color: "#${p.fg_max}",
                  preview_label_style: (fg: "#${p.yellow}"),
                  preview_metadata_group_style: (fg: "#${p.yellow}", modifiers: "Bold"),
                  highlighted_item_style: (fg: "#${p.bg}", bg: "#${p.blue}", modifiers: "Bold"),
                  current_item_style: (fg: "#${p.bg}", bg: "#${p.yellow}", modifiers: "Bold"),
                  borders_style: (fg: "#${p.border}"),
                  highlight_border_style: (fg: "#${p.blue}"),
                  tab_bar: (
                      active_style: (fg: "#${p.bg}", bg: "#${p.blue}", modifiers: "Bold"),
                      inactive_style: (fg: "#${p.muted}"),
                  ),
                  progress_bar: (
                      elapsed_style: (fg: "#${p.green}"),
                      thumb_style: (fg: "#${p.blue_bright}"),
                  ),
              )
            '')
            (file "foot.ini" (
              ''
                [main]
                initial-color-theme=${mode}
                font=${monospace}:size=13:fontfeatures=-calt:-liga:-dlig, Symbols Nerd Font Mono:size=13
              ''
              + footColors "dark" monobiome.dark
              + footColors "light" monobiome.light
            ))
            (file "fuzzel.ini" ''
              [main]
              font=${monospace}:size=14, Symbols Nerd Font:size=14

              [colors]
              background=${p.bg}fa
              text=${p.fg_max}ff
              prompt=${p.yellow}ff
              placeholder=${p.muted}ff
              border=${p.blue}ff
              selection=${p.selection}ff
              selection-text=${p.fg_max}ff
              match=${p.red}ff
              selection-match=${p.orange}ff
            '')
            (file "umbriel.toml" ''
              [colors]
              background = "#${p.bg}"
              backdrop = "#${p.bg}"
              accent_primary = "#${p.blue}"
              error = "#${p.red}"

              [colors.border]
              focused = "#${p.blue}"
              unfocused = "#${p.border}"
            '')
          ]
        );

      darkDir = themeDirFor "dark";
      lightDir = themeDirFor "light";

      applyTheme = pkgs.writeShellApplication {
        name = "apply-theme";
        runtimeInputs =
          with pkgs;
          [
            coreutils
            gnused
          ]
          # macOS provides pkill and pgrep.
          ++ lib.optionals stdenv.hostPlatform.isLinux [
            glib
            procps
            systemd
          ];
        text = ''
          mode=''${1:?expected light or dark}
          case "$mode" in
            dark) target=${darkDir} ;;
            light) target=${lightDir} ;;
            *) echo "apply-theme: unsupported mode: $mode" >&2; exit 2 ;;
          esac

          mkdir -p "$(dirname "${themeDir}")"
          if [ -d "${themeDir}" ] && [ ! -L "${themeDir}" ]; then
            rm -rf "${themeDir}"
          fi
          ln -sfn "$target" "${themeDir}"

          ${lib.optionalString isLinux ''
            gsettings set org.gnome.desktop.interface color-scheme "prefer-$mode" 2>/dev/null || true
            gsettings set org.gnome.desktop.interface gtk-theme "$([ "$mode" = dark ] && echo adw-gtk3-dark || echo adw-gtk3)" 2>/dev/null || true
          ''}

          # foot holds both palettes; the signal selects one.
          if [ "$mode" = dark ]; then pkill -USR1 -x foot || true; else pkill -USR2 -x foot || true; fi
          # nvim runs as a Nix wrapper named .nvim-wrapped.
          # pkill matches at most 15 characters of the name without -f.
          pkill -USR1 -x nvim || true
          pkill -USR1 -x '\.nvim-wrapped' || true
          if systemctl --user is-active --quiet noctalia.service 2>/dev/null && command -v noctalia >/dev/null; then
            noctalia msg theme-mode-set "$mode" >/dev/null 2>&1 || true
            if [ "$mode" = dark ]; then wp="dark-snake.jpg"; else wp="light-building.jpg"; fi
            noctalia msg wallpaper-set "$HOME/Pictures/wallpapers/$wp" >/dev/null 2>&1 || true
          fi
          # darkman starts before the compositor, so its environment has no UMBRIEL_SOCKET.
          if [ -z "''${UMBRIEL_SOCKET:-}" ] && command -v systemctl >/dev/null; then
            UMBRIEL_SOCKET=$(systemctl --user show-environment 2>/dev/null | sed -n 's/^UMBRIEL_SOCKET=//p' || true)
            export UMBRIEL_SOCKET
          fi
          if [ -n "''${UMBRIEL_SOCKET:-}" ] && command -v umbriel >/dev/null; then
            umbriel msg config-reload >/dev/null 2>&1 || true
          fi
          if tmux list-sessions >/dev/null 2>&1; then tmux source-file "${themeDir}/tmux.conf" || true; fi
          rmpc_pid=$(pgrep -x rmpc | head -1 || true)
          if [ -n "$rmpc_pid" ]; then
            rmpc remote --pid "$rmpc_pid" set theme "${themeDir}/rmpc.ron" >/dev/null 2>&1 || true
          fi

          # btop reloads its config and theme on SIGUSR2.
          pkill -USR2 -x btop || true
        '';
      };
    in
    {
      options.theme.fonts.monospace = {
        name = lib.mkOption {
          type = lib.types.str;
          default = "Berkeley Mono";
          description = "Monospace font family name.";
        };
        package = lib.mkOption {
          type = lib.types.package;
          default = berkeleyMono pkgs;
          description = "Package providing the monospace font.";
        };
      };

      config = lib.mkMerge [
        {
          fonts.fontconfig = {
            enable = true;
            defaultFonts = {
              monospace = [ config.theme.fonts.monospace.name ];
              sansSerif = [ "Noto Sans" ];
              serif = [ "Noto Serif" ];
              emoji = [ "Noto Color Emoji" ];
            };
          };

          services.darkman = lib.mkIf isLinux {
            enable = true;
            settings = {
              lat = location.latitude;
              lng = location.longitude;
              usegeoclue = false;
              portal = true;
            };
            scripts.theme = ''${lib.getExe applyTheme} "$1"'';
          };

          home.activation.themeInit = lib.hm.dag.entryAfter [ "linkGeneration" "setupLaunchAgents" ] (
            ''
              current_mode=$(cat "${themeDir}/mode" 2>/dev/null || true)
              if [ "$current_mode" = light ]; then
                target=${lightDir}
              else
                target=${darkDir}
              fi
              run mkdir -p "${config.xdg.configHome}"
              if [ -d "${themeDir}" ] && [ ! -L "${themeDir}" ]; then
                run rm -rf "${themeDir}"
              fi
              run ln -sfn "$target" "${themeDir}"
            ''
            + (
              if isLinux then
                ''
                  if ${pkgs.systemd}/bin/systemctl --user is-active --quiet darkman.service; then
                    run ${pkgs.systemd}/bin/systemctl --user start --no-block theme-sync.service
                  fi
                ''
              else
                ''
                  run /bin/launchctl kickstart -k "gui/$(id -u)/org.nix-community.home.theme-appearance" || true
                ''
            )
          );

          systemd.user.services.theme-sync = lib.mkIf isLinux {
            Unit.Description = "Apply darkman's current mode";
            Service = {
              Type = "oneshot";
              ExecStart = toString (
                pkgs.writeShellScript "theme-sync" ''
                  ${lib.getExe applyTheme} "$(${lib.getExe pkgs.darkman} get)"
                ''
              );
            };
          };

          xdg.configFile = {
            # btop only loads themes from its themes directories, by name.
            "btop/themes/monobiome.theme".source = config.lib.file.mkOutOfStoreSymlink "${themeDir}/btop.theme";
          }
          // lib.optionalAttrs isLinux {
            "noctalia/palettes/monobiome.json".text = builtins.toJSON {
              dark = noctaliaPalette monobiome.dark;
              light = noctaliaPalette monobiome.light;
            };
          };

          # macOS: dark-mode-notify runs the script at start and on every
          # appearance change, with DARKMODE=1 or 0.
          launchd.agents.theme-appearance = lib.mkIf (!isLinux) {
            enable = true;
            config = {
              ProgramArguments = [
                (lib.getExe pkgs.dark-mode-notify)
                (toString (
                  pkgs.writeShellScript "theme-appearance" ''
                    if [ "''${DARKMODE:-0}" = 1 ]; then mode=dark; else mode=light; fi
                    exec ${lib.getExe applyTheme} "$mode"
                  ''
                ))
              ];
              EnvironmentVariables.PATH = "${config.home.profileDirectory}/bin:/usr/bin:/bin:/usr/sbin:/sbin";
              KeepAlive = true;
              RunAtLoad = true;
              ProcessType = "Interactive";
            };
          };

          home.packages = [
            applyTheme
            config.theme.fonts.monospace.package
            pkgs.noto-fonts
            pkgs.noto-fonts-color-emoji
          ]
          ++ lib.optional isLinux pkgs.adwaita-icon-theme-legacy;
        }

        (lib.mkIf isLinux {
          home.pointerCursor = {
            enable = true;
            name = "Adwaita";
            package = pkgs.adwaita-icon-theme;
            size = 24;
            gtk.enable = true;
            x11.enable = true;
          };

          gtk = {
            enable = true;
            theme = {
              name = "adw-gtk3-dark";
              package = pkgs.adw-gtk3;
            };
            iconTheme = {
              name = "Adwaita";
              package = pkgs.adwaita-icon-theme;
            };
            font = {
              name = "Noto Sans";
              size = 10;
            };
          };

          qt = {
            enable = true;
            platformTheme.name = "adwaita";
            style.name = "adwaita-dark";
          };
        })
      ];
    };
}
