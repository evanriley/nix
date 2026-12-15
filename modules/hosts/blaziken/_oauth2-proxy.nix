{
  clientID = "bce6d24c-8e70-4520-a5b6-adca7160fa77";

  oidcIssuerUrl = domain: "https://id.${domain}";

  oidcSecretPreStart =
    {
      secretPath,
      clientSecretPath,
    }:
    ''
      oidc_secret="$(< "$CREDENTIALS_DIRECTORY/git-bug-oidc-secret")"
      if [[ ! "$oidc_secret" =~ ^[A-Za-z0-9]+$ ]]; then
        echo "${secretPath} is not an alphanumeric client secret; expected the secret Pocket ID shows for the git-bug client. Re-encrypt git-bug-oidc-secret.age with it." >&2
        exit 1
      fi
      umask 077
      printf '%s' "$oidc_secret" > ${clientSecretPath}
    '';
}
