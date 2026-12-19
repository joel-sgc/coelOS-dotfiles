pragma Singleton
import Quickshell
import QtQuick

// Every theme's own swatch data, generated from home/theme/palettes/ --
// edit the palettes there, not here. ThemesModal.qml previews from this
// directly (never Pal.*), so browsing never touches the live palette.
Singleton {
  readonly property var all: [
    { name: "catppuccin-frappe", family: "catppuccin-frappe", familyName: "Catppuccin Frappé", variant: "", by: "catppuccin.com", base: "#303446", mantle: "#292c3c", surface2: "#626880", subtext1: "#b5bfe2", text: "#c6d0f5", red: "#e78284", maroon: "#ea999c", peach: "#ef9f76", yellow: "#e5c890", green: "#a6d189", teal: "#81c8be", blue: "#8caaee", mauve: "#ca9ee6" },
    { name: "catppuccin-macchiato", family: "catppuccin-macchiato", familyName: "Catppuccin Macchiato", variant: "", by: "catppuccin.com", base: "#24273a", mantle: "#1e2030", surface2: "#5b6078", subtext1: "#b8c0e0", text: "#cad3f5", red: "#ed8796", maroon: "#ee99a0", peach: "#f5a97f", yellow: "#eed49f", green: "#a6da95", teal: "#8bd5ca", blue: "#8aadf4", mauve: "#c6a0f6" },
    { name: "catppuccin-mocha", family: "catppuccin-mocha", familyName: "Catppuccin Mocha", variant: "", by: "catppuccin.com", base: "#1e1e2e", mantle: "#181825", surface2: "#585b70", subtext1: "#bac2de", text: "#cdd6f4", red: "#f38ba8", maroon: "#eba0ac", peach: "#fab387", yellow: "#f9e2af", green: "#a6e3a1", teal: "#94e2d5", blue: "#89b4fa", mauve: "#cba6f7" },
    { name: "dracula", family: "dracula", familyName: "Dracula", variant: "", by: "draculatheme.com", base: "#282a36", mantle: "#282a36", surface2: "#44475a", subtext1: "#6272a4", text: "#f8f8f2", red: "#ff5555", maroon: "#ff5555", peach: "#ffb86c", yellow: "#f1fa8c", green: "#50fa7b", teal: "#8be9fd", blue: "#bd93f9", mauve: "#bd93f9" },
    { name: "everforest", family: "everforest", familyName: "Everforest", variant: "", by: "sainnhe/everforest", base: "#2d353b", mantle: "#232a2e", surface2: "#475258", subtext1: "#9da9a0", text: "#d3c6aa", red: "#e67e80", maroon: "#e67e80", peach: "#e69875", yellow: "#dbbc7f", green: "#a7c080", teal: "#83c092", blue: "#7fbbb3", mauve: "#d699b6" },
    { name: "gruvbox", family: "gruvbox", familyName: "Gruvbox", variant: "", by: "morhetz/gruvbox", base: "#282828", mantle: "#1d2021", surface2: "#504945", subtext1: "#ebdbb2", text: "#fbf1c7", red: "#fb4934", maroon: "#cc241d", peach: "#fe8019", yellow: "#fabd2f", green: "#b8bb26", teal: "#8ec07c", blue: "#83a598", mauve: "#d3869b" },
    { name: "nord", family: "nord", familyName: "Nord", variant: "", by: "nordtheme.com", base: "#2e3440", mantle: "#2e3440", surface2: "#434c5e", subtext1: "#e5e9f0", text: "#eceff4", red: "#bf616a", maroon: "#bf616a", peach: "#d08770", yellow: "#ebcb8b", green: "#a3be8c", teal: "#88c0d0", blue: "#81a1c1", mauve: "#b48ead" },
    { name: "onedark", family: "onedark", familyName: "One Dark", variant: "", by: "tal7aouy's VS Code theme", base: "#282c34", mantle: "#21252b", surface2: "#404754", subtext1: "#abb2bf", text: "#d7dae0", red: "#ef596f", maroon: "#f44747", peach: "#d19a66", yellow: "#e5c07b", green: "#89ca78", teal: "#2bbac5", blue: "#61afef", mauve: "#d55fde" },
    { name: "rosepine", family: "rosepine", familyName: "Rosé Pine", variant: "", by: "rosepinetheme.com", base: "#191724", mantle: "#191724", surface2: "#403d52", subtext1: "#908caa", text: "#e0def4", red: "#eb6f92", maroon: "#eb6f92", peach: "#ebbcba", yellow: "#f6c177", green: "#31748f", teal: "#9ccfd8", blue: "#9ccfd8", mauve: "#c4a7e7" },
    { name: "tokyonight", family: "tokyonight", familyName: "Tokyo Night", variant: "", by: "folke/tokyonight.nvim", base: "#1a1b26", mantle: "#16161e", surface2: "#414868", subtext1: "#a9b1d6", text: "#c0caf5", red: "#f7768e", maroon: "#db4b4b", peach: "#ff9e64", yellow: "#e0af68", green: "#9ece6a", teal: "#7dcfff", blue: "#7aa2f7", mauve: "#9d7cd8" }
  ]
}
