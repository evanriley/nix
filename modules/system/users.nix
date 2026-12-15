{ config, ... }:
let
  inherit (config.meta) user secrets;
in
{
  flake.modules.nixos.users =
    { config, ... }:
    {
      users.mutableUsers = false;

      users.groups.${user.name}.gid = 1000;
      users.users.${user.name} = {
        uid = 1000;
        group = user.name;
        isNormalUser = true;
        description = user.fullName;
        extraGroups = [
          "wheel"
          "video"
        ];
        hashedPasswordFile = config.age.secrets.user-password.path;
      };

      age.secrets.user-password.file = secrets + "/${user.name}-password.age";
    };

  flake.modules.darwin.users = {
    system.primaryUser = user.name;

    # nix-darwin only changes the login shell of users it manages.
    users.knownUsers = [ user.name ];
    users.users.${user.name} = {
      uid = 501;
      home = "/Users/${user.name}";
    };

    system.activationScripts.postActivation.text = ''
      if dscl . -read /Users/${user.name} dsAttrTypeNative:AvatarRepresentation >/dev/null 2>&1; then
        dscl . -delete /Users/${user.name} dsAttrTypeNative:AvatarRepresentation
      fi
      picture="/Library/User Pictures/${user.name}.jpg"
      if ! cmp -s ${./avatar.jpg} "$picture"; then
        install -m 0644 ${./avatar.jpg} "$picture"
      fi
      # dscl prints values containing spaces on their own indented line.
      if [ "$(dscl . -read /Users/${user.name} Picture 2>/dev/null | tail -n +2 | sed 's/^ *//')" != "$picture" ]; then
        dscl . -create /Users/${user.name} Picture "$picture"
      fi
      if [ "$(dscl . -read /Users/${user.name} JPEGPhoto 2>/dev/null | tail -n +2 | tr -d ' \n')" \
        != "$(xxd -p ${./avatar.jpg} | tr -d '\n')" ]; then
        dscl . -delete /Users/${user.name} JPEGPhoto 2>/dev/null || true
        records=$(mktemp)
        printf '0x0A 0x5C 0x3A 0x2C dsRecTypeStandard:Users 2 dsAttrTypeStandard:RecordName externalbinary:dsAttrTypeStandard:JPEGPhoto\n%s:%s\n' \
          ${user.name} ${./avatar.jpg} > "$records"
        dsimport "$records" /Local/Default M
        rm -f "$records"
      fi
    '';
  };
}
