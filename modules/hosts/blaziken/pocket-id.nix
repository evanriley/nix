{ config, ... }:
let
  inherit (config.meta) secrets domain;
  port = 1411;
in
{
  flake.modules.nixos.blaziken =
    { config, ... }:
    let
      proxyLocation = extra: {
        proxyPass = "http://127.0.0.1:${toString port}";
        recommendedProxySettings = false;
        extraConfig = ''
          proxy_set_header Host $host;
          proxy_set_header X-Real-IP $remote_addr;
          proxy_set_header X-Forwarded-For $remote_addr;
          proxy_set_header X-Forwarded-Proto $scheme;
          ${extra}
        '';
      };
    in
    {
      age.secrets.pocket-id-key.file = secrets + "/blaziken/pocket-id-key.age";

      services.pocket-id = {
        enable = true;
        settings = {
          APP_URL = "https://id.${domain}";
          TRUST_PROXY = true;
          HOST = "127.0.0.1";
          PORT = toString port;
          ACTORS_HOST = "127.0.0.1";
          ACTORS_PORT = "1414";
          ANALYTICS_DISABLED = true;
        };
        credentials.ENCRYPTION_KEY = config.age.secrets.pocket-id-key.path;
      };

      systemd.services.pocket-id.restartTriggers = [
        (builtins.hashFile "sha256" config.age.secrets.pocket-id-key.file)
      ];

      services.nginx.virtualHosts."id.${domain}" = {
        forceSSL = true;
        useACMEHost = domain;
        locations."/" = proxyLocation "";
        locations."/api/" = proxyLocation "limit_req zone=auth burst=20 nodelay;";
        # Until the first user exists, this endpoint makes anyone who calls it an admin.
        locations."= /api/signup/setup".return = "404";
      };
    };
}
