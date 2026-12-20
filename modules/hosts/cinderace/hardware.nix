{ inputs, ... }:
{
  flake.modules.nixos.cinderace =
    { modulesPath, pkgs, ... }:
    let
      ext4 = uuid: {
        device = "/dev/disk/by-uuid/${uuid}";
        fsType = "ext4";
        options = [
          "noatime"
          "nofail"
          "nosuid"
          "nodev"
        ];
      };
    in
    {
      imports = with inputs.nixos-hardware.nixosModules; [
        (modulesPath + "/installer/scan/not-detected.nix")
        common-cpu-amd-pstate
        common-gpu-amd
        common-pc
        common-pc-ssd
      ];

      nixpkgs.hostPlatform = "x86_64-linux";

      hardware.enableRedistributableFirmware = true;
      # linux-firmware ships only the MT7927 Wi-Fi blobs; drop once upstream
      # linux-firmware merges MR !946 (BT_RAM_CODE_MT6639_2_1_hdr.bin).
      hardware.firmware = [
        (pkgs.runCommand "mt7927-bt-firmware" { } ''
          install -Dm644 ${
            pkgs.fetchurl {
              url = "https://gitlab.com/jetm/linux-firmware/-/raw/77ad2a92acf2ac3e5ea47432b43d925ff99db909/mediatek/mt7927/BT_RAM_CODE_MT6639_2_1_hdr.bin";
              hash = "sha256-ZpxcmaDFnIXBKF09G4sxkVwtMTQaIkT07dy/1g/7vHY=";
            }
          } "$out/lib/firmware/mediatek/mt7927/BT_RAM_CODE_MT6639_2_1_hdr.bin"
        '')
      ];
      # Plymouth needs amdgpu in the initrd to draw at the panel's native mode.
      hardware.amdgpu.initrd.enable = true;

      boot.initrd.availableKernelModules = [
        "nvme"
        "xhci_pci"
        "thunderbolt"
        "usbhid"
        "usb_storage"
        "sd_mod"
      ];
      boot.kernelModules = [ "kvm-amd" ];
      # The DDR5 spd5118 driver fails deep (S3) suspend with -EBUSY on AMD i2c_piix4 SMBus.
      boot.blacklistedKernelModules = [ "spd5118" ];
      # Prevent silent fallback to freeze (s2idle), where fans stay powered with CoolerControl frozen.
      systemd.sleep.settings.Sleep.SuspendState = "mem";

      services.btrfs.autoScrub.enable = true;

      fileSystems = {
        "/mnt/Media" = ext4 "79cdba09-88c5-4f14-901b-11731d773abe";
        "/mnt/Games" = ext4 "eaf05b17-caee-4b76-8754-9ffe20d4e0fb";
        # Lidarr's database and slskd's settings store paths under /data.
        "/data" = {
          device = "/mnt/Media";
          fsType = "none";
          options = [
            "bind"
            "nofail"
            "x-systemd.requires-mounts-for=/mnt/Media"
          ];
        };
      };
    };
}
