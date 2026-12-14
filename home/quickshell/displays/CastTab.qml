import QtQuick
import QtQuick.Layouts
import ".."
import "../widgets"

// ===== CAST TAB (view) =====
// The "cast" half of the displays modal (example/Display Modes.dc.html's
// cv block): device list + stream options + route, the wps-pin pairing box,
// the connecting log and the live-session card. Presentation only -- all
// state and actions live in CastBackend.qml (`be`).
ColumnLayout {
  id: tab
  property var be: null
  spacing: 0
  readonly property string mainName: MainScreen.screen ? MainScreen.screen.name : "screen"

  // A "(•) label" option, as in the mockup's share/quality/fps rows.
  component Radio: Rectangle {
    id: radio
    property string label: ""
    property bool on: false
    property bool off: false
    signal picked()
    implicitWidth: rl.implicitWidth + 12
    implicitHeight: rl.implicitHeight
    radius: Globals.eyeCandyOff ? 0 : 2
    color: on || (ra.containsMouse && !off) ? Pal.surface1 : "transparent"
    opacity: off ? 0.35 : 1
    Row {
      id: rl
      anchors.centerIn: parent
      spacing: 6
      Mono { text: radio.on ? "(•)" : "( )"; color: radio.on ? Pal.blue : Pal.overlay1 }
      Mono { text: radio.label; color: radio.on ? Pal.subtext1 : Pal.overlay2 }
    }
    MouseArea { id: ra; anchors.fill: parent; hoverEnabled: true; cursorShape: radio.off ? Qt.ArrowCursor : Qt.PointingHandCursor; onClicked: if (!radio.off) radio.picked() }
  }

  // ================= list =================
  ColumnLayout {
    visible: be.phase === "list"
    Layout.fillWidth: true
    spacing: 0

    Box {
      Layout.fillWidth: true
      Layout.topMargin: 12
      padTop: 12; padSide: 4; padBottom: 4
      legend: "nearby"
      rightLegend: ""
      rightData: [
        Mono { text: be.scanning ? "scanning " + be.spinner : be.found.length + " found"; color: be.scanning ? Pal.yellow : Pal.overlay1 },
        TextButton {
          hPad: 4
          onClicked: be.scan()
          Mono { text: "[↻]"; color: parent.parent.hovered ? Pal.subtext1 : Pal.overlay1 }
        }
      ]

      ColumnLayout {
        Layout.fillWidth: true
        spacing: 2

        Repeater {
          model: be.found
          delegate: Rectangle {
            id: devRow
            required property string modelData
            required property int index
            readonly property var d: be.dev(modelData)
            readonly property bool sel: index === be.sel
            readonly property bool isLive: be.live !== null && be.live.id === modelData
            Layout.fillWidth: true
            implicitHeight: devLay.implicitHeight + 12
            radius: Globals.eyeCandyOff ? 0 : 4
            color: sel ? Pal.surface0 : (devMouse.containsMouse ? Pal.surface0 : "transparent")
            opacity: d.unsupported ? 0.5 : 1

            MouseArea {
              id: devMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: be.sel = devRow.index
              onDoubleClicked: { be.sel = devRow.index; be.connectSelected(); }
            }
            RowLayout {
              id: devLay
              anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; leftMargin: 6; rightMargin: 6 }
              spacing: 8
              Mono { Layout.preferredWidth: 8; text: devRow.sel ? "▌" : ""; color: Pal.blue }
              PhIcon { Layout.preferredWidth: 18; name: devRow.d.icon; font.pixelSize: 16; color: devRow.d.color; horizontalAlignment: Text.AlignHCenter }
              ColumnLayout {
                Layout.fillWidth: true
                spacing: 0
                Mono { Layout.fillWidth: true; text: devRow.d.name; color: devRow.sel ? Pal.subtext1 : Pal.overlay2; elide: Text.ElideRight }
                Mono { Layout.fillWidth: true; text: devRow.d.model + " · " + devRow.d.proto; font.pixelSize: 11; color: Pal.overlay1; elide: Text.ElideRight }
              }
              Mono {
                text: devRow.isLive ? "● casting" : devRow.d.unsupported ? "unsupported" : devRow.d.busy ? "busy" : devRow.d.pin ? "pin" : ""
                font.pixelSize: 11
                color: devRow.isLive ? Pal.green : (devRow.d.unsupported || devRow.d.busy) ? Pal.overlay1 : Pal.yellow
              }
              Mono {
                text: "▂▄▆█".slice(0, devRow.d.signal) + "·".repeat(4 - devRow.d.signal)
                color: devRow.d.signal >= 3 ? Pal.green : Pal.yellow
                font.letterSpacing: 1
              }
            }
          }
        }

        Mono {
          visible: be.scanning
          Layout.leftMargin: 6
          Layout.bottomMargin: 4
          text: "searching wi-fi direct + mdns " + be.spinner
          color: Pal.overlay1
        }
        Mono {
          visible: !be.scanning && be.found.length === 0
          Layout.fillWidth: true
          Layout.margins: 6
          wrapMode: Text.Wrap
          textFormat: Text.StyledText
          text: "no displays found · turn on screen mirroring on the tv, then <font color=\"" + Pal.yellow + "\">r</font> rescan"
          color: Pal.overlay1
        }
      }
    }

    Mono {
      visible: be.errorText !== "" || be.scanNote !== ""
      Layout.fillWidth: true
      Layout.topMargin: 10
      Layout.leftMargin: 4
      wrapMode: Text.Wrap
      text: be.errorText !== "" ? "✗ " + be.errorText : "! " + be.scanNote
      color: be.errorText !== "" ? Pal.red : Pal.yellow
      font.pixelSize: 11
    }

    Box {
      Layout.fillWidth: true
      Layout.topMargin: 16
      padTop: 12; padSide: 6; padBottom: 6
      legend: "stream"

      GridLayout {
        Layout.fillWidth: true
        columns: 2
        columnSpacing: 10
        rowSpacing: 4

        Mono { Layout.leftMargin: 4; text: "share"; color: Pal.overlay1 }
        Flow {
          Layout.fillWidth: true
          spacing: 6
          Radio { label: "mirror laptop"; on: be.source === "mirror"; onPicked: be.source = "mirror" }
          Radio { label: "extend · new display"; on: be.source === "extend"; onPicked: be.source = "extend" }
        }

        Mono { Layout.leftMargin: 4; text: "quality"; color: Pal.overlay1 }
        Flow {
          Layout.fillWidth: true
          spacing: 6
          Repeater {
            model: [720, 1080, 1440, 2160]
            delegate: Radio {
              required property int modelData
              label: be.resLabel(modelData)
              on: be.shownRes === modelData
              off: !!be.selDev && modelData > be.selDev.max
              onPicked: be.res = modelData
            }
          }
        }

        Mono { Layout.leftMargin: 4; text: "fps"; color: Pal.overlay1 }
        Flow {
          Layout.fillWidth: true
          spacing: 6
          Radio { label: "30"; on: be.fps === 30; onPicked: be.fps = 30 }
          Radio { label: "60"; on: be.fps === 60; onPicked: be.fps = 60 }
        }

        Mono { Layout.leftMargin: 4; text: "audio"; color: Pal.overlay1 }
        TextButton {
          hoverColor: Pal.surface1
          onClicked: be.audio = !be.audio
          Mono { text: be.audio ? "[x]" : "[ ]"; color: be.audio ? Pal.green : Pal.overlay1 }
          Mono { text: be.audio ? "play on the tv" : "keep on the laptop"; color: Pal.subtext1 }
        }
      }
    }

    Box {
      Layout.fillWidth: true
      Layout.topMargin: 16
      padTop: 12; padSide: 10; padBottom: 6
      legend: "route"
      rightLegend: be.selDev ? be.selDev.proto : ""
      rightColor: be.selDev && be.selDev.unsupported ? Pal.red : Pal.overlay1

      ColumnLayout {
        Layout.fillWidth: true
        spacing: 1
        Repeater {
          model: {
            const d = be.selDev;
            if (!d) return [];
            const rl = be.resLabel(be.shownRes);
            return [
              be.source === "extend" ? "hyprctl output create headless CAST-1" : "capture " + tab.mainName + " · xdg-desktop-portal · pipewire",
              d.proto === "miracast" ? "wi-fi direct p2p · wpa_supplicant"
                : d.proto === "airplay" ? "mdns _airplay._tcp · same network as the tv"
                : "mdns _googlecast._tcp · same network as the tv",
              d.proto === "miracast" ? "h.264 " + rl + " @" + be.fps + " → rtsp sink"
                : d.proto === "airplay" ? "h.264 " + rl + " @" + be.fps + " → airplay receiver"
                : "vp8 " + rl + " @" + be.fps + " → cast receiver",
              be.audio ? "audio · pipewire monitor → stream" : "audio · stays on the laptop"
            ];
          }
          delegate: RowLayout {
            required property string modelData
            Layout.fillWidth: true
            spacing: 6
            Mono { Layout.preferredWidth: 12; Layout.alignment: Qt.AlignTop; text: "→"; font.pixelSize: 11; color: Pal.overlay1 }
            Mono { Layout.fillWidth: true; wrapMode: Text.WrapAnywhere; text: modelData; font.pixelSize: 11; color: Pal.overlay2 }
          }
        }
      }
    }
  }

  // ================= pin =================
  Box {
    visible: be.phase === "pin"
    Layout.fillWidth: true
    Layout.topMargin: 12
    padTop: 16; padSide: 12; padBottom: 12
    legend: "pair"
    legendColor: Pal.blue
    rightLegend: be.selDev && be.selDev.proto === "airplay" ? "airplay · pin" : "miracast · wps pin"
    borderColor: be.pinErr ? Pal.red : Pal.surface2

    Mono {
      Layout.fillWidth: true
      Layout.bottomMargin: 10
      wrapMode: Text.Wrap
      textFormat: Text.StyledText
      text: "enter the " + be.pinDigits + "-digit pin shown on <font color=\"" + Pal.subtext1 + "\">" + (be.selDev ? be.selDev.name : "") + "</font>"
      color: Pal.overlay2
    }
    RowLayout {
      spacing: 8
      Mono { text: "❯"; color: Pal.blue }
      Rectangle {
        Layout.preferredWidth: 180
        Layout.preferredHeight: pinInput.implicitHeight + 10
        color: pinInput.activeFocus ? Pal.surface0 : Pal.crust
        Rectangle { anchors { left: parent.left; right: parent.right; bottom: parent.bottom } height: 1; color: pinInput.activeFocus ? Pal.blue : Pal.surface2 }
        TextInput {
          id: pinInput
          anchors { fill: parent; leftMargin: 8; rightMargin: 8 }
          verticalAlignment: TextInput.AlignVCenter
          color: Pal.subtext1
          font.family: Pal.mono
          font.pixelSize: 18
          font.letterSpacing: 4
          inputMethodHints: Qt.ImhDigitsOnly
          maximumLength: be.pinDigits > 4 ? be.pinDigits + 1 : be.pinDigits
          text: be.pin
          onTextEdited: {
            const v = text.replace(/\D/g, "").slice(0, be.pinDigits);
            be.pin = be.pinDigits > 4 && v.length > 4 ? v.slice(0, 4) + " " + v.slice(4) : v;
            be.pinErr = "";
            text = be.pin;
          }
          Keys.onPressed: (e) => {
            if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) { be.pair(); e.accepted = true; }
            else if (e.key === Qt.Key_Escape) { be.phase = "list"; e.accepted = true; }
          }
          Mono {
            visible: pinInput.text.length === 0
            anchors.verticalCenter: parent.verticalCenter
            text: be.pinDigits > 4 ? "••••" + " " + "•".repeat(be.pinDigits - 4) : "•".repeat(be.pinDigits)
            font.pixelSize: 18; font.letterSpacing: 4; color: Pal.overlay1
          }
        }
      }
    }
    Mono { visible: be.pinErr !== ""; Layout.topMargin: 8; text: be.pinErr; color: Pal.red }
  }
  // Focus the field when pairing starts; the modal takes it back afterwards.
  property alias pinField: pinInput
  Connections {
    target: tab.be
    function onPhaseChanged() { if (tab.be.phase === "pin") Qt.callLater(() => pinInput.forceActiveFocus()); }
  }

  // ================= connecting =================
  Box {
    visible: be.phase === "connecting"
    Layout.fillWidth: true
    Layout.topMargin: 12
    padTop: 14; padSide: 10; padBottom: 10
    legend: "connecting · " + (be.dev(be.target) ? be.dev(be.target).name : "")
    legendColor: Pal.yellow
    rightLegend: Math.min(be.step, be.steps.length) + "/" + be.steps.length

    ColumnLayout {
      Layout.fillWidth: true
      spacing: 2
      Repeater {
        model: be.steps
        delegate: RowLayout {
          required property string modelData
          required property int index
          readonly property bool done: index < be.step
          readonly property bool cur: index === be.step
          Layout.fillWidth: true
          spacing: 8
          Mono { Layout.preferredWidth: 14; text: done ? "✓" : cur ? be.spinner : "·"; color: done ? Pal.green : cur ? Pal.yellow : Pal.surface2 }
          Mono { Layout.fillWidth: true; wrapMode: Text.Wrap; text: modelData; color: done ? Pal.overlay2 : cur ? Pal.subtext1 : Pal.overlay1 }
        }
      }
    }
  }

  // ================= live =================
  Box {
    visible: be.phase === "live" && be.live !== null
    Layout.fillWidth: true
    Layout.topMargin: 12
    padTop: 16; padSide: 12; padBottom: 10
    legend: "● casting"
    legendColor: Pal.green
    rightLegend: be.live ? be.fmtTime(be.now - be.live.start) : ""
    rightColor: Pal.overlay2
    borderColor: Pal.green

    RowLayout {
      Layout.fillWidth: true
      spacing: 12
      Rectangle {
        Layout.preferredWidth: 40; Layout.preferredHeight: 40
        radius: Globals.eyeCandyOff ? 0 : 8
        color: Pal.surface1
        PhIcon { anchors.centerIn: parent; name: be.liveDev ? be.liveDev.icon : "screencast"; font.pixelSize: 22; color: be.liveDev ? be.liveDev.color : Pal.subtext1 }
      }
      ColumnLayout {
        Layout.fillWidth: true
        spacing: 0
        Mono { Layout.fillWidth: true; text: be.liveDev ? be.liveDev.name : ""; elide: Text.ElideRight }
        Mono { Layout.fillWidth: true; text: be.liveDev ? be.liveDev.model + " · " + be.liveDev.proto : ""; color: Pal.overlay1; elide: Text.ElideRight }
      }
      TextButton {
        onClicked: be.changeDevice()
        Mono { text: "[change]"; color: parent.parent.hovered ? Pal.subtext1 : Pal.overlay2 }
      }
    }

    DashedLine { Layout.fillWidth: true; Layout.topMargin: 10 }
    GridLayout {
      Layout.fillWidth: true
      Layout.topMargin: 8
      columns: 2
      columnSpacing: 12
      rowSpacing: 2
      Repeater {
        model: {
          const L = be.live, d = be.liveDev;
          if (!L || !d) return [];
          const br = { 720: 4, 1080: 8, 1440: 12, 2160: 20 };
          const mbps = (br[L.res] * L.fps / 30 * 0.75 + Math.sin(be.now / 1500) * 0.6).toFixed(1);
          const lat = (d.proto === "miracast" ? 72 : 180) + Math.round(Math.sin(be.now / 2300) * 8);
          return [["share", L.source === "extend" ? "extended display CAST-1" : "mirroring " + tab.mainName],
                  ["quality", be.resLabel(L.res) + " @" + L.fps],
                  ["stream", mbps + " Mbps · " + lat + " ms"],
                  ["audio", L.audio ? "on the tv" : "on the laptop"]].reduce((a, b) => a.concat(b), []);
        }
        delegate: Mono {
          required property string modelData
          required property int index
          Layout.column: index % 2
          color: index % 2 === 0 ? Pal.overlay1 : Pal.subtext1
          text: modelData
        }
      }
    }
  }
}
