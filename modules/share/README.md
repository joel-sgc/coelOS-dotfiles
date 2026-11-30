# File sharing (modules/share)

```
quickshell (services/ShareHub.qml)  <- unix socket ->  coel-shared  <- stdio ->  backends
                                                       (this module)             modules/airdrop/bridge
```

`coel-shared` is a socket-activated user service (`coel-share.socket`, logs: `journalctl --user -u coel-share`). It
merges devices by name into one tile, routes sends, files what is received into `~/Downloads/Shared/<sender>/`, keeps
"your devices" in `~/.local/state/coel-share/devices.json` and builds the payload (clipboard, last screenshot,
`coel-pick-file`). The shell's side of the protocol is documented in `ShareHub.qml`. `COEL_SHARE_DEMO=1` in the shell's
environment swaps in fake devices (`ShareDemo.qml`, `ipc call share demo incoming|airdrop|own|no-airdrop`).

## Adding a network

Set `services.coel-share.backends.<localsend|quickshare|airdrop> = [ command ... ]` from the network's module. The hub
appends `--dir DIR` (where received files go) and speaks one JSON object per line:

| to the backend (`op`) | from the backend (`ev`) |
|---|---|
| `discover {on}` | `state {available, reason, visibility, radio}` |
| `visibility {value: off\|everyone}` | `looking {on}`, `device {id, name, kind}`, `gone {id}` |
| `send {id, files, urls}` | `waiting`, `progress {sent, total}`, `done`, `declined`, `failed {why}`, `cancelled` (all `{id}`) |
| `cancel {id?}` | `incoming {req, from, model, files, urls, timeout, pin?}`, `withdrawn {req}` |
| `accept {req}`, `decline {req}` | `receiving {req}`, `received {req, paths, urls}`, `receive_failed {req, why}` |

Closing stdin asks the backend to give back what it holds and exit. `modules/airdrop/bridge/src/protocol.rs` is the
reference.

## Rules (deliberate)

- The hub never accepts anything by itself. The design's auto-accept for your own devices needs a backend that can
  prove who is sending; AirDrop can't (a name anyone can copy), so don't add it there.
- Received links are copied to the clipboard, never opened.
- A backend decides how long its hardware stays up after `discover {on: false}`.

## Not built

Quick Share and LocalSend, the `coel-share` CLI, the Dolphin "Share..." menu, receive progress (AirDrop's library
reports none), keyboard accept / decline in the pill, and any arbitration of the Wi-Fi card with Miracast.
