let
  sessionService =
    {
      description,
      exec,
      service ? { },
      unit ? { },
    }:
    {
      Unit = {
        Description = description;
        PartOf = [ "graphical-session.target" ];
        After = [ "graphical-session.target" ];
        Requisite = [ "graphical-session.target" ];
      }
      // unit;
      Service = {
        ExecStart = exec;
        Restart = "on-failure";
        RestartSec = 2;
      }
      // service;
      Install.WantedBy = [ "graphical-session.target" ];
    };
in
{ config, ... }:
{
  flake.lib = { inherit sessionService; };

  flake.modules.homeManager.session =
    { pkgs, ... }:
    {
      dotfiles.config = [
        "foot"
        "fuzzel"
      ];

      home.packages = with pkgs; [
        fuzzel
        foot
        wl-clipboard
        wtype
        python3
        yubikey-touch-detector
      ];

      systemd.user.services = {
        yubikey-touch-detector = sessionService {
          description = "YubiKey touch notifications";
          exec = "${pkgs.yubikey-touch-detector}/bin/yubikey-touch-detector";
          service.Environment = [ "YUBIKEY_TOUCH_DETECTOR_LIBNOTIFY=true" ];
        };
      };
    };
}
