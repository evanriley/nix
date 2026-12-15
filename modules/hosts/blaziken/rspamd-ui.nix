{ config, ... }:
let
  inherit (config.meta) domain user;
  inherit (config.flake.lib) hardenedServiceConfig;
  oauth2Helper = import ./_oauth2-proxy.nix;
  oauth2ProxyPort = 4181;
  oauth2ProxyClientSecret = "/run/oauth2-proxy-rspamd/client-secret";
in
{
  flake.modules.nixos.blaziken =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      oauth2ProxyAddress = "127.0.0.1:${toString oauth2ProxyPort}";
      authenticatedEmails = pkgs.writeText "authenticated-emails" user.email;
      oauth2ProxyFlags = [
        "--provider=oidc"
        "--oidc-issuer-url=${oauth2Helper.oidcIssuerUrl domain}"
        "--client-id=${oauth2Helper.clientID}"
        "--client-secret-file=${oauth2ProxyClientSecret}"
        "--cookie-secret-file=%d/cookie-secret"
        "--redirect-url=https://rspamd.${domain}/oauth2/callback"
        "--proxy-prefix=/oauth2"
        "--http-address=http://${oauth2ProxyAddress}"
        "--cookie-secure=true"
        "--cookie-httponly=true"
        "--authenticated-emails-file=${authenticatedEmails}"
        "--approval-prompt=auto"
        "--reverse-proxy=true"
        "--trusted-proxy-ip=127.0.0.1"
      ];
    in
    {
      services.nginx.virtualHosts."rspamd.${domain}" = {
        forceSSL = true;
        useACMEHost = domain;
        locations."/" = {
          proxyPass = "http://unix:/run/rspamd/worker-controller.sock:/";
          recommendedProxySettings = false;
          extraConfig = ''
            proxy_set_header X-Forwarded-For "";
            proxy_set_header X-Real-IP "";
            auth_request /oauth2/auth;
            error_page 401 = @redirectToOauth2Login;
          '';
        };
        locations."/oauth2/" = {
          proxyPass = "http://${oauth2ProxyAddress}";
          extraConfig = ''
            auth_request off;
            proxy_set_header X-Scheme                $scheme;
            proxy_set_header X-Auth-Request-Redirect $scheme://$host$request_uri;
          '';
        };
        locations."= /oauth2/auth" = {
          proxyPass = "http://${oauth2ProxyAddress}/oauth2/auth";
          extraConfig = ''
            auth_request off;
            proxy_set_header X-Scheme         $scheme;
            proxy_set_header Content-Length   "";
            proxy_pass_request_body           off;
          '';
        };
        locations."@redirectToOauth2Login" = {
          return = "307 /oauth2/start?rd=$request_uri";
          extraConfig = ''
            auth_request off;
          '';
        };
      };

      systemd.services.oauth2-proxy-rspamd = {
        description = "OAuth2 Proxy for rspamd";
        wantedBy = [ "multi-user.target" ];
        after = [
          "network-online.target"
          "nginx.service"
          "pocket-id.service"
        ];
        wants = [
          "network-online.target"
          "nginx.service"
          "pocket-id.service"
        ];
        startLimitIntervalSec = 0;
        serviceConfig = hardenedServiceConfig // {
          DynamicUser = true;
          ExecStart = "${lib.getExe pkgs.oauth2-proxy} ${lib.escapeShellArgs oauth2ProxyFlags}";
          Restart = "always";
          RestartSec = "5s";
          RuntimeDirectory = "oauth2-proxy-rspamd";
          RuntimeDirectoryMode = "700";
          LoadCredential = [
            "git-bug-oidc-secret:${config.age.secrets.git-bug-oidc-secret.path}"
            "cookie-secret:${config.age.secrets.oauth2-proxy-cookie-secret.path}"
          ];
          RestrictAddressFamilies = [
            "AF_UNIX"
            "AF_INET"
            "AF_INET6"
          ];
        };
        # oauth2-proxy sends the client secret file verbatim, trailing newline
        # included.
        preStart = oauth2Helper.oidcSecretPreStart {
          secretPath = config.age.secrets.git-bug-oidc-secret.path;
          clientSecretPath = oauth2ProxyClientSecret;
        };
        restartTriggers = [
          (builtins.hashFile "sha256" config.age.secrets.git-bug-oidc-secret.file)
          (builtins.hashFile "sha256" config.age.secrets.oauth2-proxy-cookie-secret.file)
        ];
      };
    };
}
