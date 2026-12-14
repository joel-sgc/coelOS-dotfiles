pragma Singleton
import Quickshell
import QtQuick

// Every theme's own swatch data, generated from home/theme/palettes/ --
// edit the palettes there, not here. ThemesModal.qml previews from this
// directly (never Pal.*), so browsing never touches the live palette.
Singleton {
  readonly property var all: [
    { name: "catppuccin-mocha", base: "#1e1e2e", mantle: "#181825", surface2: "#585b70", subtext1: "#bac2de", text: "#cdd6f4", red: "#f38ba8", peach: "#fab387", yellow: "#f9e2af", green: "#a6e3a1", teal: "#94e2d5", blue: "#89b4fa", mauve: "#cba6f7" },
    { name: "everforest", base: "#2d353b", mantle: "#232a2e", surface2: "#475258", subtext1: "#9da9a0", text: "#d3c6aa", red: "#e67e80", peach: "#e69875", yellow: "#dbbc7f", green: "#a7c080", teal: "#83c092", blue: "#7fbbb3", mauve: "#d699b6" },
    { name: "onedark", base: "#282c34", mantle: "#21252b", surface2: "#404754", subtext1: "#abb2bf", text: "#d7dae0", red: "#ef596f", peach: "#d19a66", yellow: "#e5c07b", green: "#89ca78", teal: "#2bbac5", blue: "#61afef", mauve: "#d55fde" }
  ]
}
