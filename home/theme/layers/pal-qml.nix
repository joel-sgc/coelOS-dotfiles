{ theme }:

# Renders home/quickshell/widgets/Pal.qml from the active palette
# (home/theme/default.nix) -- every field is a straight passthrough since
# every palette carries the full Catppuccin-named slot set, so there's
# exactly one place QML colors come from. Wired into the build in
# home/quickshell.nix, which overlays the result onto an otherwise-untouched
# copy of ./quickshell.
let
  mix = (import ../hex-mix.nix).mix;
  # The login/lock screen's backdrop gradient (Greeter.qml, Lock.qml), tinted
  # toward the theme's signature `primary` hue instead of a flat neutral
  # ramp -- confirmed live that surface0/mantle/crust alone read as "still
  # blue-ish" even under Everforest, since those neutrals are themselves
  # fairly desaturated blue-grays; this is what actually carries the theme's
  # identity across onto that screen.
  glowTop = mix theme.surface0 theme.primary 0.22;
  glowMid = mix theme.mantle theme.primary 0.14;
  glowDeep = mix theme.crust theme.primary 0.08;
in
''
pragma Singleton
import Quickshell
import QtQuick

// Colors/fonts shared by every desktop widget. Generated from the active
// palette (home/theme/default.nix) by home/theme/layers/pal-qml.nix --
// edit the palette, not here.
Singleton {
  readonly property color text: "${theme.text}"
  readonly property color subtext1: "${theme.subtext1}"
  readonly property color subtext0: "${theme.subtext0}"
  readonly property color overlay2: "${theme.overlay2}"
  readonly property color overlay1: "${theme.overlay1}"
  readonly property color overlay0: "${theme.overlay0}"
  readonly property color surface2: "${theme.surface2}"
  readonly property color surface1: "${theme.surface1}"
  readonly property color surface0: "${theme.surface0}"
  readonly property color base: "${theme.base}"
  readonly property color mantle: "${theme.mantle}"
  readonly property color crust: "${theme.crust}"

  readonly property color rosewater: "${theme.rosewater}"
  readonly property color flamingo: "${theme.flamingo}"
  readonly property color pink: "${theme.pink}"
  readonly property color red: "${theme.red}"
  readonly property color maroon: "${theme.maroon}"
  readonly property color peach: "${theme.peach}"
  readonly property color yellow: "${theme.yellow}"
  readonly property color green: "${theme.green}"
  readonly property color teal: "${theme.teal}"
  readonly property color sky: "${theme.sky}"
  readonly property color sapphire: "${theme.sapphire}"
  readonly property color blue: "${theme.blue}"
  readonly property color lavender: "${theme.lavender}"
  readonly property color mauve: "${theme.mauve}"

  readonly property color track: "${theme.track}"
  readonly property color ring: "${theme.ring}"
  readonly property color scrim: "${theme.scrim}"
  readonly property color primary: "${theme.primary}"

  // Login/lock screen backdrop gradient stops -- see this file's own
  // comment on why these are tinted rather than the flat neutral ramp.
  readonly property color glowTop: "${glowTop}"
  readonly property color glowMid: "${glowMid}"
  readonly property color glowDeep: "${glowDeep}"

  readonly property string mono: "JetBrains Mono"
  // Solid weather icons; falls back to the Regular weight until the
  // Phosphor-Fill font (home/quickshell-phosphor-font.nix) is installed.
  readonly property string fillFamily: Qt.fontFamilies().indexOf("Phosphor-Fill") >= 0 ? "Phosphor-Fill" : "Phosphor"
}
''
