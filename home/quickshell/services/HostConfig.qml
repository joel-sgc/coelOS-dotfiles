pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// What this machine has, for the shell: /etc/coel/host.json (configuration.nix,
// from hosts/<name>/host.nix) plus what can be detected at runtime. With no
// file (not rebuilt yet) everything counts as present.
Singleton {
  id: root

  FileView {
    id: file
    path: Quickshell.env("COEL_HOST_JSON") || "/etc/coel/host.json"
    blockLoading: true
    printErrors: false
  }
  readonly property var info: {
    try { return JSON.parse(file.text()); } catch (e) { return null; }
  }
  function has(feature) { return !info || !!info.features[feature]; }

  readonly property bool vpn: has("vpn")
  readonly property bool tailscale: has("tailscale")
  readonly property bool share: has("airdrop") || has("quickshare") || has("localsend")
  readonly property bool cast: has("miracast") || has("gcast")
  readonly property string vpnLabel: info && info.vpnName ? info.vpnName + " (GlobalProtect)" : "GlobalProtect"
  readonly property string serverHost: info ? info.server.sshHost : "server"
  readonly property string serverName: (info && info.server.name) || serverHost

  // ---- this machine's settings layer (see settings.toml's header) ----
  FileView {
    id: hostnameFile
    path: "/proc/sys/kernel/hostname"
    blockLoading: true
  }
  readonly property string hostSettingsPath: Quickshell.env("COEL_HOST_SETTINGS")
    || (Quickshell.env("HOME") + "/.nixos/hosts/" + hostnameFile.text().trim() + "/settings.toml")

  // ---- backlight: the first device the kernel exposes, "" on a desktop ----
  property string backlight: ""
  Process {
    running: true
    command: ["sh", "-c", "ls -d /sys/class/backlight/* 2>/dev/null | head -n 1"]
    stdout: StdioCollector { onStreamFinished: root.backlight = text.trim() }
  }
}
