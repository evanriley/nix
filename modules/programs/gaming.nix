{ config, inputs, ... }:
let
  inherit (config.meta) user secrets;
  inherit (config.flake.lib) sessionService;
  replaysDir = "Videos/Replays";
in
{
  flake.modules.nixos.gaming =
    { config, pkgs, ... }:
    let
      home = config.users.users.${user.name}.home;
    in
    {
      age.secrets.craftplan-anthropic-key = {
        file = secrets + "/cinderace/craftplan-anthropic-key.age";
        owner = user.name;
      };

      programs.steam.enable = true;
      # No capSysNice: Steam's sandbox then refuses to start gamescope (nixpkgs#351516).
      programs.gamescope.enable = true;

      programs.gamemode.enable = true;
      users.users.${user.name}.extraGroups = [ "gamemode" ];

      programs.gpu-screen-recorder.enable = true;

      environment.systemPackages = [
        pkgs.faugus-launcher
        pkgs.xivlauncher
      ];

      boot.kernelModules = [ "ntsync" ];
      services.udev.extraRules = ''
        KERNEL=="ntsync", MODE="0660", TAG+="uaccess"
      '';

      boot.kernel.sysctl."kernel.split_lock_mitigate" = 0;

      services.borgmatic.configurations.home.exclude_patterns = map (path: "${home}/${path}") [
        ".local/share/Steam/appcache"
        ".local/share/Steam/clientui"
        ".local/share/Steam/depotcache"
        ".local/share/Steam/logs"
        ".local/share/Steam/package"
        ".local/share/Steam/steamrt32"
        ".local/share/Steam/steamrt64"
        ".local/share/Steam/steamui"
        ".local/share/Steam/ubuntu12_32"
        ".local/share/Steam/ubuntu12_64"
        ".local/share/Steam/config/htmlcache"
        ".local/share/Steam/steamapps/common"
        ".local/share/Steam/steamapps/downloading"
        ".local/share/Steam/steamapps/shadercache"
        ".local/share/Steam/steamapps/temp"
        ".local/share/Steam/steamapps/workshop"
        "Faugus/battlenet/drive_c/Program Files (x86)/World of Warcraft/Data"
        replaysDir
      ];
    };

  flake.modules.homeManager.gaming =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      replayDir = "${config.home.homeDirectory}/${replaysDir}";
      sizeArg = lib.optionalString (config.gaming.replay.size != null) "-s ${config.gaming.replay.size}";
      notifySaved = pkgs.writeShellScript "replay-saved" ''
        exec ${pkgs.libnotify}/bin/notify-send --app-name=Replay "Replay saved" "$1"
      '';

      craftplanDir = "%h/Developer/craftplan";
      craftplanSnapshotService =
        { description, scope }:
        {
          Unit = {
            Description = description;
            ConditionPathExists = "${craftplanDir}/gold/__main__.py";
            OnSuccess = [
              "craftplan-alerts.service"
              "craftplan-track-record.service"
            ];
            StartLimitIntervalSec = "30min";
            StartLimitBurst = 4;
          };
          Service = {
            Type = "oneshot";
            WorkingDirectory = craftplanDir;
            ExecStart = "${pkgs.python314}/bin/python3 -m gold snapshot ${scope}";
            Restart = "on-failure";
            RestartSec = "2min";
            Nice = 19;
            IOSchedulingClass = "idle";
          };
        };

    in
    {
      options.gaming.craftplan.enable = lib.mkEnableOption "craftplan gold snapshots, alerts, and web UI";

      options.gaming.replay.enable = lib.mkEnableOption "the GPU Screen Recorder replay buffer";

      options.gaming.replay.size = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        example = "2560x1440";
        description = "Replay buffer resolution; null records at the monitor's size.";
      };

      config = lib.mkMerge [
        {
          # Shift+Print saves the buffer; the system module installs the KMS capture wrapper.
          systemd.user.services.gpu-screen-recorder-replay =
            lib.mkIf config.gaming.replay.enable
              (sessionService {
                description = "GPU Screen Recorder replay buffer";
                # AV1 plays in Firefox and Discord, unlike HEVC.
                exec = "/run/current-system/sw/bin/gpu-screen-recorder -w screen ${sizeArg} -f 60 -k av1 -bm cbr -q 40000 -r 60 -c mkv -a default_output -sc ${notifySaved} -o ${replayDir}";
                service.ExecStartPre = "${pkgs.coreutils}/bin/mkdir -p ${replayDir}";
              });

          programs.umbriel.settings.keybinds."Shift+Print" = lib.mkIf config.gaming.replay.enable {
            action = "spawn systemctl --user kill --signal=SIGUSR1 --kill-whom=main gpu-screen-recorder-replay.service";
            repeat = false;
          };

          # Steam and Faugus both list compatibilitytools.d. Not named GE-Proton: umu
          # treats that name as "download the latest GE-Proton".
          home.file.".local/share/Steam/compatibilitytools.d/GE-Proton-Nix".source =
            pkgs.proton-ge-bin.steamcompattool;

          # In home.packages, not manta's NixOS module: CI evaluates the system
          # configurations and cannot fetch the private repository.
          home.packages = [
            pkgs.wowup-cf
            inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.tradeskillmaster
            inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.wagoapp
            inputs.manta.packages.${pkgs.stdenv.hostPlatform.system}.default
          ];

          systemd.user.services.steam = sessionService {
            description = "Steam";
            exec = "/run/current-system/sw/bin/steam -silent";
          };

          programs.mangohud = {
            enable = true;
            settings = {
              toggle_hud = "Shift_R+F12";
              position = "top-left";
              fps = true;
              frametime = true;
              frame_timing = true;
              gpu_stats = true;
              gpu_temp = true;
              gpu_power = true;
              cpu_stats = true;
              cpu_temp = true;
              ram = true;
              vram = true;
            };
          };
        }

        (lib.mkIf config.gaming.craftplan.enable {
          systemd.user.services.craftplan-snapshot = craftplanSnapshotService {
            description = "Snapshot tracked auction house prices";
            scope = "--tracked";
          };

          systemd.user.services.craftplan-snapshot-full = craftplanSnapshotService {
            description = "Snapshot the full auction house market";
            scope = "--full";
          };

          systemd.user.services.craftplan-alerts = {
            Unit = {
              Description = "Check craftplan gold alerts";
              ConditionPathExists = "${craftplanDir}/gold/alerts_engine.py";
            };
            Service = {
              Type = "oneshot";
              WorkingDirectory = craftplanDir;
              ExecStart = "${pkgs.python314}/bin/python3 -m gold.alerts check";
              Environment = "PATH=${pkgs.libnotify}/bin";
              Nice = 19;
              IOSchedulingClass = "idle";
            };
          };

          systemd.user.services.craftplan-track-record = {
            Unit = {
              Description = "Log the craftplan Today recommendations";
              ConditionPathExists = "${craftplanDir}/gold/trackrecord.py";
            };
            Service = {
              Type = "oneshot";
              WorkingDirectory = craftplanDir;
              ExecStart = "${pkgs.python314}/bin/python3 -m gold track record";
              Nice = 19;
              IOSchedulingClass = "idle";
            };
          };

          systemd.user.services.craftplan-track-score = {
            Unit = {
              Description = "Score the craftplan recommendations past their horizon";
              ConditionPathExists = "${craftplanDir}/gold/trackrecord.py";
            };
            Service = {
              Type = "oneshot";
              WorkingDirectory = craftplanDir;
              ExecStart = "${pkgs.python314}/bin/python3 -m gold track score";
              Nice = 19;
              IOSchedulingClass = "idle";
            };
          };

          systemd.user.services.craftplan-web = {
            Unit = {
              Description = "Serve the craftplan gold web UI";
              ConditionPathExists = "${craftplanDir}/gold/__main__.py";
            };
            Service = {
              WorkingDirectory = craftplanDir;
              ExecStart = "${pkgs.python314}/bin/python3 -m gold serve";
              Environment = "CRAFTPLAN_ANTHROPIC_KEY_FILE=/run/agenix/craftplan-anthropic-key";
              Restart = "always";
              RestartSec = 2;
              Nice = 10;
            };
            Install.WantedBy = [ "default.target" ];
          };

          systemd.user.timers.craftplan-snapshot = {
            Unit.Description = "Snapshot tracked auction house prices hourly";
            Timer = {
              OnCalendar = "*:35";
              Persistent = true;
            };
            Install.WantedBy = [ "timers.target" ];
          };

          systemd.user.timers.craftplan-track-score = {
            Unit.Description = "Score the craftplan recommendations every 6 hours";
            Timer = {
              OnCalendar = "00/6:50";
              Persistent = true;
            };
            Install.WantedBy = [ "timers.target" ];
          };

          systemd.user.timers.craftplan-snapshot-full = {
            Unit.Description = "Snapshot the full auction house market daily";
            Timer = {
              OnCalendar = "*-*-* 04:45:00";
              Persistent = true;
            };
            Install.WantedBy = [ "timers.target" ];
          };
        })
      ];
    };
}
