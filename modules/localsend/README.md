# LocalSend (modules/localsend)

`coel_localsend.py` is a backend of `modules/share`: LocalSend protocol v2 (https://github.com/localsend/protocol),
stdlib only. Logs: `journalctl --user -u coel-share`. Check: `localsend`.

- Devices are found by multicast (224.0.0.167:53317). Because that doesn't cross Tailscale or reach us from a
  phone hosting a hotspot, each online tailnet peer, the default gateway and any address that contacted us in the
  last 10 minutes are also asked directly. This runs while visible too, not just while searching: otherwise a phone
  can't learn of us with the menu closed. There is no subnet scan on purpose (it looks like port scanning on a
  campus network).
- **Always asks.** The protocol doesn't verify senders. Receiving exists only while visible ("on", until the hub
  restarts). A PIN is neither required nor supported: a receiver that wants one makes the send fail.
- Sending pins the TLS certificate to the announced fingerprint, and presents ours: the phone app (2.2) rejects
  callers without one (`certificate required`), although the published spec doesn't mention it.
- Port 53317 is open in the firewall on every network, but only listened on while searching, visible or transferring.
  It can't run beside the official LocalSend app (same port).
- Folders can't be sent. Links and copied text are sent as messages.
- A transfer holds AirDrop and Quick Share off the Wi-Fi card (`WIFI` in `coel_shared.py`). Releasing AirDrop
  reconnects Wi-Fi, so a send retries its connection for 15 s.

When devices don't appear, with the share menu closed (it needs the port) and the other app open:
`python3 -I modules/localsend/coel_localsend.py --dir /tmp/ls --name CoelOS --watch 30` logs all discovery traffic
(add `--tailscale tailscale` to probe the tailnet).

## Open

- Works with the Android app over its hotspot and over Tailscale (the app in the foreground). On the campus network
  `LUC` neither finds the other (client isolation is suspected, unconfirmed); there is no Bluetooth or Wi-Fi Direct
  fallback in the protocol.
- Multicast discovery has no test.
