# Quick Share (modules/quickshare)

`coel-quickshare` (`bridge/`) plugs Quick Share into `modules/share`, on the library of
[quickshare-direct](https://github.com/papshmeare/quickshare-direct) (GPL-3.0, so the bridge is too), pinned in
`flake.nix`. Logs: `journalctl --user -u coel-share`; root helpers: `journalctl -u quickshare-ap -u quickshare-join`.
`quickshare-direct send FILE` still works for debugging.

- **Sending** finds phones over Bluetooth (the phone has Quick Share open on "Receive" or is visible to everyone),
  then moves to the phone's direct link or the shared network. Folders can't be sent; links go as a text file.
- Phones rotate their Bluetooth address and L2CAP channel number, and an advertised pair answers only once. So the
  bridge runs its own search (not the library's, which picks the strongest cached entry): it forgets cached receivers
  when a search starts, takes the newest advertisement, and a send waits for an unused one (`Spent`, 60 s). Don't
  remove devices during a send: the GATT fallback needs the entry.
- **Never abort a task that is starting a Bluetooth search**: bluer only registers the stop afterwards, and the search
  stays on. The search is LE only. If it ever sticks: `bluetoothctl power off`, then `on`.
- **Receiving** exists only while "everyone" visibility is on (10 minutes) or a request is open. It always asks.
- Limits (`bridge/src/track.rs`): prompt 60 s, phone's answer 90 s, no progress 90 s.

## Constraints

- **`safe-filenames.patch` is a security fix**: upstream (like `rqs_lib` in rquickshare and its forks) joins the
  sender's file name to the download folder unchecked, so an accepted transfer can create files anywhere the user can
  write, and the prompt shows only the base name. Never ship an unpatched build.
- `phone-plaintext-link.patch`: on a link the phone hosts, it turns the UKEY2 layer off if its offer says so, and
  rejects encrypted frames ("bad file" after 100 %). Files are then protected by that link's WPA2 only.
- `send-confirmation.patch`: upstream reports a send as finished even if the phone never confirms.
- `cargoLock` for the bridge: after bumping the pin, copy the library to `lib/` beside a copy of `bridge/`, start
  from its `Cargo.lock` and run cargo there.
- **Tailscale on the phone breaks receiving over the direct link**: the phone joins it, never opens the file
  connection and falls back to Bluetooth (very slow). **"Allow local network access" does not fix it** (tried, Nothing
  Phone 3). What does: Tailscale's app-based split tunneling, excluding Google Play services (which runs Quick Share).
  Why LAN access isn't enough is unconfirmed. Tailscale on the laptop was not the cause: a phone connected normally
  with it on.
- The two helpers run as root and are upstream's scripts; ours only narrows the firewall zone. Re-read them before
  bumping the pin.
- The direct link may disconnect Wi-Fi for a transfer when it can't share the card's channels
  (`QS_SINGLE_CHANNEL=auto`).
- The Wi-Fi card is shared: `coel-shared` holds AirDrop off it while Quick Share transfers, and the other way round.
  Miracast (`modules/miracast`) is not arbitrated.

## Time before a send starts

Measured with the upstream helper: 10-14 s to open the Bluetooth link, the accept on the phone, then up to 7 s to join
the phone's link (nearly all waiting to find it; `package.nix` shortens that) and about 1 s to move over. The phone
picks the direct link even on a shared network, because the library only offers it that (`QSD_SEND_MEDIUMS` changes
it; untried).

## Open

- Receiving 300 MB over the direct link ran at about 2 MB/s.
