{
  flake.lib = {
    hardenedServiceConfig = {
      NoNewPrivileges = true;
      CapabilityBoundingSet = "";
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
      PrivateDevices = true;
      ProtectProc = "invisible";
      ProcSubset = "pid";
      ProtectClock = true;
      ProtectHostname = true;
      ProtectKernelTunables = true;
      ProtectKernelModules = true;
      ProtectKernelLogs = true;
      ProtectControlGroups = true;
      RestrictNamespaces = true;
      RestrictRealtime = true;
      RestrictSUIDSGID = true;
      LockPersonality = true;
      SystemCallArchitectures = "native";
      SystemCallFilter = [
        "@system-service"
        "~@privileged @resources"
      ];
      UMask = "0077";
    };

    languageServers =
      pkgs: with pkgs; [
        nixd
        clang-tools
        rust-analyzer
        zls
        basedpyright
        ocamlPackages.ocaml-lsp
        clojure-lsp
        gleam
      ];

    mkPodmanNetwork =
      {
        config,
        lib,
        network,
      }:
      let
        podman = lib.getExe config.virtualisation.podman.package;
      in
      {
        service = {
          description = "Podman network ${network}";
          wantedBy = [ "multi-user.target" ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = "${podman} network create --ignore ${network}";
          };
        };
        depend = {
          requires = [ "podman-network-${network}.service" ];
          after = [ "podman-network-${network}.service" ];
        };
      };

    mkTailscaleServe =
      {
        config,
        lib,
        pkgs,
      }:
      let
        tailscale = lib.getExe config.services.tailscale.package;
        flock = "${lib.getExe' pkgs.util-linux "flock"} /run/lock/tailscale-serve";
      in
      {
        unit,
        title,
        port,
        address ? "127.0.0.1",
      }:
      {
        description = "Serve ${title} on the tailnet";
        after = [
          "tailscaled.service"
          unit
        ];
        wants = [ "tailscaled.service" ];
        wantedBy = [ "multi-user.target" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStartPre = "${tailscale} wait --timeout=60s";
          ExecStart = "${flock} ${tailscale} serve --bg --https=${toString port} http://${address}:${toString port}";
          ExecStop = "${flock} ${tailscale} serve --https=${toString port} off";
          Restart = "on-failure";
          RestartSec = 10;
        };
      };
  };
}
