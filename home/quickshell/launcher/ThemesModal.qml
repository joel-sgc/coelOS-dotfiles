import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Io
import QtQuick
import QtQuick.Layouts
import ".."
import "../widgets"

// ===== THEMES (modal) =====
// Browse and switch the color palette, opened from the launcher's system
// tab. Family/variant browsing, the preview and swatches are drawn
// straight from Themes.qml's own per-theme data, never Pal.*, so browsing
// never touches the live palette -- only Apply (coel-theme-switch,
// home/theme-cache.nix) actually changes anything. Shape follows
// example/Themes.dc.html's mockup, with two cuts from it: no live
// whole-desktop preview while browsing (there's no safe way to
// provisionally swap the real Pal singleton without actually applying and
// restarting the panel -- the preview pane below uses the generated SVG
// stand-in, home/theme/preview-svg.nix, instead), and no separate
// "glance" toast after finishing (the done phase already serves as the
// confirmation).
PanelWindow {
  id: root

  property bool shown: false
  property string phase: "browse" // browse | apply | done
  property string sel: "" // theme id currently highlighted while browsing
  property string cur: "" // theme id actually active right now
  property string prevName: "" // for undo, after an apply
  property var doneSteps: [] // step ids coel-theme-switch has reported done
  property int wpSel: -1 // -1 = keep current; else index into suggestedWallpapers
  property var suggestedWallpapers: []

  // What coel-theme-switch actually does, in the order it does it
  // (home/theme-cache.nix's own mark_step calls) -- [id, icon, label,
  // note, tag]. micro/cli have no live mechanism at all (kmscon's
  // palette lives in a systemd unit, fastfetch/ls/git/bat configs are
  // only written at a real rebuild), so they're marked done immediately
  // and say so via their tag rather than claiming "now".
  readonly property var seq: [
    ["shell", "squares-four", "shell", "bar, pill, launcher, desktop, lock", "now"],
    ["hyprland", "app-window", "hyprland", "borders and the border gradient", "now"],
    ["ghostty", "terminal-window", "ghostty", "every open window reloads its colors", "now"],
    ["micro", "code", "micro", "new files pick it up; an open file keeps its own", "new files"],
    ["gtk", "app-window", "gtk", "libadwaita/adw-gtk3 apps, the file chooser", "now"],
    ["qt", "squares-four", "qt", "new windows pick it up when reopened", "new windows"],
    ["cli", "terminal", "cli", "fastfetch, tty colors", "next run"],
    ["boot", "power", "boot", "boot splash and login screen", "next boot"],
  ]
  readonly property var roles: [
    ["base", "window, card"], ["mantle", "deeper surfaces"], ["surface2", "borders, buttons"],
    ["text", "text"], ["subtext1", "secondary text"], ["red", "danger, variables"],
    ["maroon", "errors"], ["peach", "warnings, heavy work"], ["yellow", "keys, highlights"],
    ["green", "success"], ["teal", "info, nix"], ["blue", "accent, focus"], ["mauve", "rollback, media"],
  ]

  // ---- family/variant grouping (every theme is its own single-variant
  // family today; this is ready for one to grow more without a UI change) ----
  readonly property var families: {
    const byFam = {};
    const order = [];
    for (const t of Themes.all) {
      if (!byFam[t.family]) {
        byFam[t.family] = { id: t.family, familyName: t.familyName, by: t.by, variants: [] };
        order.push(t.family);
      }
      byFam[t.family].variants.push(t);
    }
    return order.map(id => byFam[id]);
  }
  function themeByName(n) { return Themes.all.find(t => t.name === n) || Themes.all[0]; }
  function famIndexOf(n) {
    const fam = themeByName(n).family;
    return families.findIndex(f => f.id === fam);
  }
  function findActive() {
    for (const t of Themes.all) if (t.base === Pal.base.toString() && t.blue === Pal.blue.toString()) return t.name;
    return Themes.all.length ? Themes.all[0].name : "";
  }

  // ---- contrast (WCAG relative luminance) ----
  function srgbLin(v) { v /= 255; return v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4); }
  function luminance(hex) {
    const r = parseInt(hex.substr(1, 2), 16), g = parseInt(hex.substr(3, 2), 16), b = parseInt(hex.substr(5, 2), 16);
    return 0.2126 * srgbLin(r) + 0.7152 * srgbLin(g) + 0.0722 * srgbLin(b);
  }
  function contrastRatio(a, b) {
    const x = luminance(a), y = luminance(b);
    return (Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05);
  }

  function open() {
    const mon = Hyprland.focusedMonitor;
    if (mon) for (const s of Quickshell.screens) if (s.name === mon.name) root.screen = s;
    cur = findActive();
    sel = cur;
    phase = "browse";
    doneSteps = [];
    wpSel = -1;
    shown = true;
    Qt.callLater(() => keys.forceActiveFocus());
  }
  function close() {
    if (phase === "apply") return;
    shown = false;
  }
  function move(delta) {
    const n = families.length;
    if (!n) return;
    const nf = families[(famIndexOf(sel) + delta + n) % n];
    sel = nf.variants[0].name;
  }
  function vary(delta) {
    const fam = families[famIndexOf(sel)];
    if (!fam || fam.variants.length < 2) return;
    const vi = fam.variants.findIndex(t => t.name === sel);
    sel = fam.variants[(vi + delta + fam.variants.length) % fam.variants.length].name;
  }
  function apply() {
    if (phase === "apply" || sel === cur) return;
    prevName = cur;
    cur = sel;
    phase = "apply";
    doneSteps = [];
    wpSel = -1;
    applyProc.command = ["sh", "-c",
      "exec coel-theme-switch \"$1\" >\"$HOME/.cache/coel-theme-switch.log\" 2>&1", "sh", cur];
    applyProc.running = true;
  }
  function undo() {
    if (!prevName || phase !== "done") return;
    sel = prevName;
    apply();
  }
  function finish() {
    if (wpSel >= 0 && suggestedWallpapers[wpSel]) {
      Quickshell.execDetached(["coel-set-wallpaper", suggestedWallpapers[wpSel]]);
    }
    shown = false;
  }

  // ---- progress, reported live by coel-theme-switch itself ----
  FileView {
    id: progressFile
    path: Quickshell.env("XDG_RUNTIME_DIR") + "/coel-theme-switch-progress.json"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: { try { root.doneSteps = JSON.parse(text()); } catch (e) {} }
  }

  Process {
    id: applyProc
    onExited: {
      // Force every step to its done state regardless of what the
      // progress file last reported -- the process having exited is the
      // one unambiguous "there is nothing left to wait for" signal; a
      // step whose mark_step call never landed (killed mid-switch, say)
      // must not leave the modal stuck mid-sequence forever.
      root.doneSteps = root.seq.map(s => s[0]);
      root.phase = "done";
      wallpaperListProc.command = ["sh", "-c",
        "find \"$1\" -type f \\( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.webp' \\) 2>/dev/null | shuf -n 3",
        "sh", Quickshell.env("HOME") + "/Pictures/wallpapers"];
      wallpaperListProc.running = true;
    }
  }
  Process {
    id: wallpaperListProc
    stdout: StdioCollector {
      onStreamFinished: root.suggestedWallpapers = text.split("\n").filter(l => l.length > 0)
    }
  }

  visible: shown
  onVisibleChanged: if (visible) Qt.callLater(() => keys.forceActiveFocus())
  anchors { top: true; bottom: true; left: true; right: true }
  color: "transparent"
  exclusionMode: ExclusionMode.Ignore
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
  WlrLayershell.namespace: "coel-themes"

  Rectangle {
    anchors.fill: parent
    color: Qt.alpha(Pal.scrim, 0.62)
    MouseArea { anchors.fill: parent }
  }

  Item {
    id: keys
    anchors.fill: parent
    focus: true
    Keys.onPressed: (e) => {
      e.accepted = true;
      if (root.phase === "apply") return;
      if (root.phase === "done") {
        const n = root.suggestedWallpapers.length;
        if (e.key === Qt.Key_Right || e.key === Qt.Key_L) { root.wpSel = root.wpSel >= n - 1 ? -1 : root.wpSel + 1; return; }
        if (e.key === Qt.Key_Left || e.key === Qt.Key_H) { root.wpSel = root.wpSel <= -1 ? n - 1 : root.wpSel - 1; return; }
        if (e.key === Qt.Key_U) { root.undo(); return; }
        if ((e.key === Qt.Key_Return || e.key === Qt.Key_Enter || e.key === Qt.Key_Escape) && !e.isAutoRepeat) { root.finish(); return; }
        e.accepted = false;
        return;
      }
      if (e.key === Qt.Key_Escape) { root.close(); return; }
      if (e.key === Qt.Key_Up || e.key === Qt.Key_K) { root.move(-1); return; }
      if (e.key === Qt.Key_Down || e.key === Qt.Key_J) { root.move(1); return; }
      if (e.key === Qt.Key_Right || e.key === Qt.Key_L) { root.vary(1); return; }
      if (e.key === Qt.Key_Left || e.key === Qt.Key_H) { root.vary(-1); return; }
      if ((e.key === Qt.Key_Return || e.key === Qt.Key_Enter) && !e.isAutoRepeat) { root.apply(); return; }
      e.accepted = false;
    }
  }

  Rectangle {
    id: dialog
    width: Math.min(820, root.width - 32)
    x: (root.width - width) / 2
    y: Math.max(24, (root.height - height) / 2)
    height: body.implicitHeight + 20
    radius: Globals.eyeCandyOff ? 0 : 16
    color: Pal.base
    border.width: 1
    border.color: Pal.surface2

    MouseArea { anchors.fill: parent }

    ColumnLayout {
      id: body
      anchors { left: parent.left; right: parent.right; top: parent.top; leftMargin: 16; rightMargin: 16; topMargin: 10 }
      spacing: 10

      // ---- header ----
      RowLayout {
        Layout.fillWidth: true
        spacing: 8
        PhIcon { name: "palette"; font.pixelSize: 15; color: Pal.blue }
        Mono { text: "themes"; font.weight: Font.Medium; color: Pal.blue }
        Mono { text: "─ coelOS ─"; color: Pal.overlay1 }
        Item { Layout.fillWidth: true }
        Mono { text: "in use"; color: Pal.overlay1 }
        Row {
          spacing: 3
          Repeater {
            model: ["blue", "green", "yellow", "red", "mauve"]
            delegate: Rectangle {
              required property string modelData
              width: 11; height: 11; radius: 2
              color: root.themeByName(root.cur)[modelData]
              border.width: 1; border.color: Pal.surface2
            }
          }
        }
        Mono { text: root.themeByName(root.cur).familyName; color: Pal.text }
        TextButton {
          onClicked: root.close()
          Mono { text: "[×]"; color: parent.parent.hovered ? Pal.red : Pal.overlay1 }
        }
      }

      // ---- body: family list (left) + phase-dependent pane (right) ----
      RowLayout {
        Layout.fillWidth: true
        spacing: 18

        ColumnLayout {
          id: famList
          Layout.preferredWidth: 260
          Layout.alignment: Qt.AlignTop
          spacing: 2

          Repeater {
            model: root.families
            delegate: ColumnLayout {
              id: famRow
              required property var modelData
              required property int index
              Layout.fillWidth: true
              spacing: 4
              readonly property bool on: root.famIndexOf(root.sel) === famRow.index
              readonly property bool inUse: root.themeByName(root.cur).family === famRow.modelData.id

              Rectangle {
                Layout.fillWidth: true
                implicitHeight: famInner.implicitHeight + 14
                radius: Globals.eyeCandyOff ? 0 : 6
                color: famRow.on ? Pal.surface2 : "transparent"

                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.sel = famRow.modelData.variants[0].name
                }

                RowLayout {
                  id: famInner
                  anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; leftMargin: 10; rightMargin: 10 }
                  spacing: 8
                  Row {
                    spacing: 3
                    Repeater {
                      model: ["blue", "green", "yellow", "red", "mauve"]
                      delegate: Rectangle {
                        required property string modelData
                        width: 11; height: 11; radius: 2
                        color: famRow.modelData.variants[0][modelData]
                        border.width: 1; border.color: Pal.surface2
                      }
                    }
                  }
                  Mono {
                    Layout.fillWidth: true
                    text: famRow.modelData.familyName
                    color: famRow.on ? Pal.text : Pal.subtext1
                    elide: Text.ElideRight
                  }
                  Mono { visible: famRow.inUse; text: "● in use"; color: Pal.green }
                  Mono { visible: !famRow.inUse && famRow.modelData.variants.length > 1; text: String(famRow.modelData.variants.length); color: Pal.overlay1 }
                }
              }

              // Variant chips -- never shown today (every family has one
              // variant), ready for when one doesn't.
              Row {
                visible: famRow.on && famRow.modelData.variants.length > 1
                Layout.leftMargin: 58
                spacing: 4
                Repeater {
                  model: famRow.modelData.variants
                  delegate: TextButton {
                    required property var modelData
                    hPad: 8
                    onClicked: root.sel = modelData.name
                    Mono { text: modelData.variant; color: modelData.name === root.sel ? Pal.text : Pal.overlay1 }
                  }
                }
              }
            }
          }
        }

        ColumnLayout {
          Layout.fillWidth: true
          Layout.minimumWidth: 420
          spacing: 10

          // ---- browse: preview + name/author/contrast + swatches ----
          ColumnLayout {
            visible: root.phase === "browse"
            Layout.fillWidth: true
            spacing: 10

            Rectangle {
              // Real desktop screenshots (assets/screenshots/theme-*.png,
              // 2256x1504) -- fixed, not fillWidth, same reasoning as
              // before: let it sit at a sensible thumbnail size rather
              // than stretching across the whole pane.
              Layout.preferredWidth: Math.min(400, parent.width)
              Layout.preferredHeight: width * 1504 / 2256
              Layout.alignment: Qt.AlignHCenter
              radius: Globals.eyeCandyOff ? 0 : 10
              color: "transparent"
              border.width: 1
              border.color: Pal.surface2
              clip: true
              Image {
                anchors.fill: parent
                // Absolute file:// URL, not a relative path -- same
                // convention the done-phase wallpaper thumbnails already
                // use below, and the only one with any precedent in this
                // codebase for loading a file outside home/quickshell/'s
                // own tree.
                source: "file://" + Quickshell.env("HOME") + "/.nixos/assets/screenshots/theme-" + root.sel + ".png"
                asynchronous: true
                fillMode: Image.PreserveAspectFit
                // Fixed, not bound to this item's own width/height: those
                // are still 0 the first time this binding evaluates
                // (before layout has run), and an Image whose sourceSize
                // was 0x0 at load time doesn't retry just because the
                // binding later resolves to something real.
                sourceSize: Qt.size(400, 266)
              }
            }

            RowLayout {
              Layout.fillWidth: true
              spacing: 12
              Mono {
                text: root.themeByName(root.sel).familyName
                font.pixelSize: 14
                font.weight: Font.Medium
                color: Pal.text
              }
              Mono { text: root.themeByName(root.sel).by; color: Pal.overlay1 }
              Item { Layout.fillWidth: true }
              Mono {
                readonly property real cr: root.contrastRatio(root.themeByName(root.sel).text, root.themeByName(root.sel).base)
                readonly property real dr: root.contrastRatio(root.themeByName(root.sel).subtext1, root.themeByName(root.sel).base)
                text: "contrast · text " + cr.toFixed(1) + " · secondary " + dr.toFixed(1)
                color: Pal.overlay1
              }
            }

            GridLayout {
              Layout.fillWidth: true
              columns: 7
              rowSpacing: 6
              columnSpacing: 8
              Repeater {
                model: root.roles
                delegate: ColumnLayout {
                  required property var modelData
                  spacing: 3
                  Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: 28
                    radius: Globals.eyeCandyOff ? 0 : 5
                    color: root.themeByName(root.sel)[modelData[0]]
                    border.width: 1
                    border.color: Pal.surface2
                  }
                  Mono { text: modelData[0]; font.pixelSize: 11; color: Pal.subtext1 }
                  Mono { text: modelData[1]; font.pixelSize: 10; color: Pal.overlay1; elide: Text.ElideRight; Layout.maximumWidth: 70 }
                }
              }
            }
          }

          // ---- apply/done: step sequence ----
          Box {
            visible: root.phase === "apply" || root.phase === "done"
            Layout.fillWidth: true
            legend: root.phase === "done" ? "applied in coelOS" : "applying"
            legendColor: root.phase === "done" ? Pal.green : Pal.blue
            spacing: 4

            Repeater {
              model: root.seq
              delegate: RowLayout {
                required property var modelData
                required property int index
                Layout.fillWidth: true
                readonly property bool done: root.doneSteps.indexOf(modelData[0]) >= 0
                readonly property bool now: !done && index === root.doneSteps.length && root.phase === "apply"
                spacing: 12
                PhIcon {
                  visible: done
                  name: modelData[4] === "now" ? "check" : "clock"
                  color: modelData[4] === "now" ? Pal.green : Pal.yellow
                }
                PhIcon {
                  visible: now
                  name: "circle-notch"
                  color: Pal.blue
                  RotationAnimation on rotation {
                    running: now && !Globals.eyeCandyOff
                    loops: Animation.Infinite
                    from: 0; to: 360; duration: 1100
                    onRunningChanged: if (!running) parent.rotation = 0
                  }
                }
                PhIcon { visible: !done && !now; name: "circle"; color: Pal.overlay0; font.pixelSize: 12 }
                Mono { Layout.preferredWidth: 60; text: modelData[2]; color: Pal.text }
                Mono { Layout.fillWidth: true; text: modelData[3]; color: Pal.overlay1; elide: Text.ElideRight }
                Mono { text: done ? modelData[4] : ""; color: modelData[4] === "now" ? Pal.green : Pal.yellow; font.pixelSize: 11 }
              }
            }
          }

          // ---- done: wallpaper choice ----
          ColumnLayout {
            visible: root.phase === "done"
            Layout.fillWidth: true
            spacing: 6
            Mono { text: "matching wallpapers · or keep yours"; color: Pal.overlay1 }
            RowLayout {
              spacing: 10
              Repeater {
                model: root.suggestedWallpapers
                delegate: ColumnLayout {
                  required property string modelData
                  required property int index
                  spacing: 4
                  Rectangle {
                    implicitWidth: 120; implicitHeight: 75
                    radius: Globals.eyeCandyOff ? 0 : 8
                    border.width: 2
                    border.color: root.wpSel === index ? Pal.blue : "transparent"
                    color: "transparent"
                    clip: true
                    Image {
                      anchors.fill: parent
                      anchors.margins: 2
                      source: "file://" + modelData
                      fillMode: Image.PreserveAspectCrop
                    }
                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.wpSel = index }
                  }
                }
              }
              ColumnLayout {
                spacing: 4
                Rectangle {
                  implicitWidth: 120; implicitHeight: 75
                  radius: Globals.eyeCandyOff ? 0 : 8
                  color: "transparent"
                  border.width: root.wpSel === -1 ? 2 : 1
                  border.color: root.wpSel === -1 ? Pal.blue : Pal.surface2
                  PhIcon { anchors.centerIn: parent; name: "image"; font.pixelSize: 22; color: Pal.overlay1 }
                  MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.wpSel = -1 }
                }
                Mono { text: "keep current"; color: root.wpSel === -1 ? Pal.text : Pal.overlay1; font.pixelSize: 11 }
              }
            }
          }
        }
      }

      // ---- footer ----
      RowLayout {
        Layout.fillWidth: true
        Layout.topMargin: 4
        visible: root.phase === "browse"
        Hints { items: [["j k", "family"], ["h l", "variant"], ["⏎", "apply"], ["esc", "close"]] }
        Item { Layout.fillWidth: true }
        Rectangle {
          readonly property bool inUse: root.sel === root.cur
          implicitWidth: pillLabel.implicitWidth + 32
          implicitHeight: 28
          radius: Globals.eyeCandyOff ? 0 : 6
          color: inUse ? Pal.overlay0 : Pal.blue
          Mono {
            id: pillLabel
            anchors.centerIn: parent
            text: parent.inUse ? "in use" : "apply"
            font.weight: Font.Medium
            color: Pal.base
          }
          MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.apply() }
        }
      }
      Hints {
        Layout.topMargin: 4
        visible: root.phase === "done"
        items: [["← →", "wallpaper"], ["⏎ esc", "done"], ["u", "undo: back to " + root.themeByName(root.prevName || "onedark").familyName]]
      }
    }
  }
}
