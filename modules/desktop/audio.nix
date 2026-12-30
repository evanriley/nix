{
  flake.modules.nixos.audio =
    let
      ssdpReplyRule = "nixos-fw -p udp --sport 1900 -j ACCEPT";
      deleteRule = rule: "iptables -w -D ${rule} 2>/dev/null || true\n";
    in
    {
      security.rtkit.enable = true;

      # mDNS discovery for AirPlay (RAOP) speakers.
      services.avahi = {
        enable = true;
        nssmdns4 = true;
        openFirewall = true;
      };

      services.pipewire = {
        enable = true;
        alsa.enable = true;
        alsa.support32Bit = true;
        pulse.enable = true;
        wireplumber.enable = true;
        extraConfig.pipewire."10-airplay"."context.modules" = [
          {
            name = "libpipewire-module-raop-discover";
            args = { };
          }
        ];
      };

      networking.firewall = {
        # Sonos live WAV stream server (TCP 4534) and AirPlay RAOP audio/control (UDP 6001-6002).
        allowedTCPPorts = [ 4534 ];
        allowedUDPPortRanges = [
          {
            from = 6001;
            to = 6002;
          }
        ];
        # Allow unicast SSDP replies from Sonos speakers to ephemeral local ports.
        extraCommands = deleteRule ssdpReplyRule + "iptables -w -A ${ssdpReplyRule}\n";
        extraStopCommands = deleteRule ssdpReplyRule;
      };
    };
}
