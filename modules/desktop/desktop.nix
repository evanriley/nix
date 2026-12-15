{ config, ... }:
let
  inherit (config.meta) user;

  # xdg-desktop-portal reads only the current desktop's config, so each
  # compositor module adds these to its own xdg.portal.config entry.
  portalInterfaces = {
    "org.freedesktop.impl.portal.Settings" = [ "darkman" ];
    "org.freedesktop.impl.portal.FileChooser" = [ "gtk" ];
    "org.freedesktop.impl.portal.Access" = [ "gtk" ];
    "org.freedesktop.impl.portal.Notification" = [ "gtk" ];
    "org.freedesktop.impl.portal.Secret" = [ "gnome-keyring" ];
    "org.freedesktop.impl.portal.Inhibit" = [ "none" ];
  };
in
{
  flake.lib = { inherit portalInterfaces; };

  flake.modules.nixos.desktop =
    { config, pkgs, ... }:
    {
      networking.networkmanager.enable = true;
      users.users.${user.name}.extraGroups = [ "networkmanager" ];

      xdg.portal = {
        enable = true;
        extraPortals = [
          pkgs.xdg-desktop-portal-gtk
          pkgs.darkman
          pkgs.gnome-keyring
        ];
      };

      services.gnome.gnome-keyring.enable = true;

      security.polkit.enable = true;
      programs.dconf.enable = true;
      services.gvfs.enable = true;
      services.udisks2.enable = true;

      environment.sessionVariables.NIXOS_OZONE_WL = "1";

      # AccountsService has no declarative config, and its users file also holds
      # the last GDM session, so only the Icon= line is managed.
      system.activationScripts.avatar = ''
        icon=/var/lib/AccountsService/icons/${user.name}
        usersFile=/var/lib/AccountsService/users/${user.name}
        changed=

        install -d -m 0775 /var/lib/AccountsService/icons
        install -d -m 0700 /var/lib/AccountsService/users
        if ! ${pkgs.diffutils}/bin/cmp -s ${../system/avatar.jpg} "$icon"; then
          install -m 0644 ${../system/avatar.jpg} "$icon"
          changed=1
        fi

        if [ ! -e "$usersFile" ] || ! grep -qx '\[User\]' "$usersFile"; then
          printf '[User]\nIcon=%s\n' "$icon" >> "$usersFile"
          chmod 0600 "$usersFile"
          changed=1
        elif ! grep -qx "Icon=$icon" "$usersFile"; then
          if grep -q '^Icon=' "$usersFile"; then
            ${pkgs.gnused}/bin/sed -i "s|^Icon=.*|Icon=$icon|" "$usersFile"
          else
            ${pkgs.gnused}/bin/sed -i "/^\[User\]$/a Icon=$icon" "$usersFile"
          fi
          changed=1
        fi

        # accounts-daemon caches users; skip at boot, where systemd is not up yet.
        if [ -n "$changed" ] && [ -d /run/systemd/system ]; then
          ${config.systemd.package}/bin/systemctl try-restart --no-block accounts-daemon.service
        fi
      '';
    };
}
