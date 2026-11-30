# Quick Share (modules/quickshare)

Built on [quickshare-direct](https://github.com/papshmeare/quickshare-direct) (GPL-3.0), pinned in `flake.nix`.
**Hardware trial only** (`trial.nix`): the library isn't connected to coel-share yet. Nothing starts by itself.

```
sudo systemctl start quickshare-bt-connectable     # once per boot, for Bluetooth
systemctl --user start quickshare-direct           # receiver, visible while running; `stop` when done
journalctl --user -u quickshare-direct -f
quickshare-direct devices                          # phones in receive mode (Bluetooth)
quickshare-direct send FILE...                     # [--to NAME]
journalctl -u quickshare-ap -u quickshare-join     # the root helpers (direct link)
```

Received files: `~/Downloads/QuickShare-trial`. Keep the AirDrop modal closed and its visibility off during tests:
the radio is shared, and an AirDrop session ends by reconnecting Wi-Fi. Same for Miracast.

## Constraints

- **`safe-filenames.patch` is a security fix**: upstream (like `rqs_lib` in rquickshare and its forks) joins the
  sender's file name to the download folder unchecked, so an accepted transfer can create files anywhere the user can
  write, and the prompt shows only the base name. Never ship an unpatched build.
- The two helpers run as root and are upstream's scripts; ours only narrows the firewall zone. Re-read them before
  bumping the pin.
- The direct link may disconnect Wi-Fi for a transfer when it can't share the card's channels
  (`QS_SINGLE_CHANNEL=auto`).
- The sender can't be verified (a name and a PIN), so it must always ask.
