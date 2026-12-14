pragma Singleton
import Quickshell
import QtQuick

// Colors/fonts shared by every desktop widget. Generated from the active
// palette (home/theme/default.nix) by home/theme/layers/pal-qml.nix --
// edit the palette, not here.
Singleton {
  readonly property color text: "#d7dae0"
  readonly property color subtext1: "#abb2bf"
  readonly property color subtext0: "#9da5b4"
  readonly property color overlay2: "#7f848e"
  readonly property color overlay1: "#5c6370"
  readonly property color overlay0: "#4b5263"
  readonly property color surface2: "#404754"
  readonly property color surface1: "#2f343e"
  readonly property color surface0: "#2c313c"
  readonly property color base: "#282c34"
  readonly property color mantle: "#21252b"
  readonly property color crust: "#1e2127"

  readonly property color rosewater: "#ef596f"
  readonly property color flamingo: "#ef596f"
  readonly property color pink: "#d55fde"
  readonly property color red: "#ef596f"
  readonly property color maroon: "#f44747"
  readonly property color peach: "#d19a66"
  readonly property color yellow: "#e5c07b"
  readonly property color green: "#89ca78"
  readonly property color teal: "#2bbac5"
  readonly property color sky: "#2bbac5"
  readonly property color sapphire: "#61afef"
  readonly property color blue: "#61afef"
  readonly property color lavender: "#74b6fb"
  readonly property color mauve: "#d55fde"

  readonly property color track: "#353b45"
  readonly property color ring: "#6b7385"
  readonly property color scrim: "#181a1f"
  readonly property color primary: "#61afef"

  // Login/lock screen backdrop gradient stops -- see this file's own
  // comment on why these are tinted rather than the flat neutral ramp.
  readonly property color glowTop: "#384d63"
  readonly property color glowMid: "#2a3846"
  readonly property color glowDeep: "#232c37"

  readonly property string mono: "JetBrains Mono"
  // Solid weather icons; falls back to the Regular weight until the
  // Phosphor-Fill font (home/quickshell-phosphor-font.nix) is installed.
  readonly property string fillFamily: Qt.fontFamilies().indexOf("Phosphor-Fill") >= 0 ? "Phosphor-Fill" : "Phosphor"
}
