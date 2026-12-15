{
  flake.modules.nixos.cinderace =
    { config, ... }:
    {
      boot.extraModulePackages = [ config.boot.kernelPackages.nct6687d ];
      boot.kernelModules = [ "nct6687" ];
      # MAG X870E TOMAHAWK MAX WIFI (MS-7E59) uses the same msi_alt1 EC layout as the
      # non-MAX board (not in nct6687d's DMI table yet), and MSI's EC ignores manual PWM
      # writes unless all 7 curve points are overwritten via msi_fan_brute_force=1.
      boot.extraModprobeConfig = ''
        options nct6687 fan_config=msi_alt1 msi_fan_brute_force=1
      '';

      programs.coolercontrol.enable = true;

      # Written by CoolerControl.
      services.borgmatic.configurations.home.source_directories = [ "/etc/coolercontrol" ];
    };
}
