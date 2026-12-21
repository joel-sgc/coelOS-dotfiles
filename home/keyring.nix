{ lib, ... }:

{
  # pam_gnome_keyring only auto-unlocks the keyring named `login`, but some
  # app had made a separate "Default keyring" (its own password) the
  # `default` alias, so every secret lookup raised an unlock prompt. Pin the
  # alias back to `login`.
  #
  # Only touches the file when it differs, and only if the keyring dir
  # exists (a fresh machine already gets `login` as default). A running
  # daemon keeps its in-memory alias until the next login; for the current
  # session use:
  #   gdbus call --session --dest org.freedesktop.secrets \
  #     --object-path /org/freedesktop/secrets \
  #     --method org.freedesktop.Secret.Service.SetAlias default \
  #     /org/freedesktop/secrets/collection/login
  #
  # Secrets that were stored in the old Default keyring are NOT moved by this
  # (e.g. re-run coel-vpn-set-password for the GlobalProtect password).
  home.activation.keyringDefaultIsLogin = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    keyrings="$HOME/.local/share/keyrings"
    if [ -d "$keyrings" ] && [ "$(cat "$keyrings/default" 2>/dev/null)" != "login" ]; then
      $DRY_RUN_CMD sh -c 'printf login > "$1"' _ "$keyrings/default"
    fi
  '';
}
