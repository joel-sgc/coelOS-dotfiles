.pragma library

// Phosphor icon codepoints, by name -- plain ASCII hex literals, never the
// glyphs themselves (see AGENTS.md: private-use characters are invisible
// to an AI assistant reading this file, so keeping them out of source
// entirely is what stops a rewrite from silently dropping one).
//
// Resolved to a real character at QML runtime via String.fromCharCode, so
// this works identically whether quickshell reads the deployed
// ~/.config/quickshell or this repo directly (home/hyprland.nix's
// exec-once uses -c straight at ./home/quickshell for quick reload while
// developing) -- unlike a Nix-build-time text substitution, there's no
// build step these codepoints depend on either way.
//
// Codepoints come from phosphor-icons/core's src/icons.ts (the "Regular"
// weight -- every weight shares the same codepoint per icon name, only the
// glyph shapes differ between font files).
const codepoints = {
  // files/
  "git-branch": 0xe278, // ph-git-branch
  "check-square": 0xe186, // ph-check-square
  "scissors": 0xeae0, // ph-scissors
  "copy": 0xe1ca, // ph-copy
  "trash": 0xe4a6, // ph-trash
  "folder-plus": 0xe258, // ph-folder-plus
  "file-plus": 0xe236, // ph-file-plus
  "check": 0xe182, // ph-check
  "sort-ascending": 0xe444, // ph-sort-ascending
  "clipboard": 0xe196, // ph-clipboard
  "eye": 0xe220, // ph-eye
  "info": 0xe2ce, // ph-info
  "eject": 0xe212, // ph-eject
  "usb": 0xe956, // ph-usb
  "hard-drive": 0xe29e, // ph-hard-drive
  "hard-drives": 0xe2a0, // ph-hard-drives
  "cloud-slash": 0xe1b6, // ph-cloud-slash
  "plugs-connected": 0xeb5a, // ph-plugs-connected
  "textbox": 0xeb0a, // ph-textbox
  "columns": 0xe546, // ph-columns
  "rows": 0xe5a2, // ph-rows
  "squares-four": 0xe464, // ph-squares-four
  "play-circle": 0xe3d2, // ph-play-circle
  "house": 0xe2c2, // ph-house
  "snowflake": 0xe5aa, // ph-snowflake
  "file-doc": 0xeb1e, // ph-file-doc
  "image": 0xe2ca, // ph-image
  "code": 0xe1bc, // ph-code
  "folder": 0xe24a, // ph-folder
  "file-image": 0xea24, // ph-file-image
  "file-code": 0xe914, // ph-file-code
  "cube": 0xe1da, // ph-cube
  "file-video": 0xea22, // ph-file-video
  "file-md": 0xed50, // ph-file-md
  "file-text": 0xe23a, // ph-file-text
  "arrow-up": 0xe08e, // ph-arrow-up
  "funnel": 0xe266, // ph-funnel
  "warning": 0xe4e0, // ph-warning
  "desktop": 0xe560, // ph-desktop
  "video-camera": 0xe4da, // ph-video-camera
  // share/ and island/sources/ShareSource.qml
  "share-fat": 0xed52, // ph-share-fat
  "share-network": 0xe408, // ph-share-network
  "device-mobile-camera": 0xe1e2, // ph-device-mobile-camera
  "device-tablet": 0xe1e6, // ph-device-tablet
  "warning-circle": 0xe4e2, // ph-warning-circle
  "link-simple": 0xe2e6, // ph-link-simple
  "file-pdf": 0xe702, // ph-file-pdf
  "file-zip": 0xe958, // ph-file-zip
  "file": 0xe230, // ph-file
  "folder-open": 0xe256, // ph-folder-open
  "minus-circle": 0xe32c, // ph-minus-circle

  cpu: 0xe610, // ph-cpu

  bluetooth: 0xe0da, // ph-bluetooth
  "bluetooth-connected": 0xe0dc, // ph-bluetooth-connected
  "bluetooth-slash": 0xe0de, // ph-bluetooth-slash

  "wifi-high": 0xe4ea, // ph-wifi-high
  "wifi-medium": 0xe4ee, // ph-wifi-medium
  "wifi-low": 0xe4ec, // ph-wifi-low
  "wifi-slash": 0xe4f2, // ph-wifi-slash
  network: 0xedde, // ph-network (wired/ethernet)

  "speaker-high": 0xe44a, // ph-speaker-high
  "speaker-low": 0xe44c, // ph-speaker-low
  "speaker-x": 0xe45c, // ph-speaker-x (muted)

  "battery-full": 0xe0c0, // ph-battery-full (generic, non-tiered)
  "battery-charging": 0xe0ba, // ph-battery-charging

  // PowerDropdown.qml
  lightning: 0xe2de, // ph-lightning (performance profile)
  scales: 0xe750, // ph-scales (balanced profile)
  leaf: 0xe2da, // ph-leaf (power-saver profile)
  lock: 0xe2fa, // ph-lock (lock)
  moon: 0xe330, // ph-moon (suspend)
  snowflake: 0xe5aa, // ph-snowflake (hibernate)
  "arrow-clockwise": 0xe036, // ph-arrow-clockwise (reboot)
  power: 0xe3da, // ph-power (shut down)

  // BluetoothDropdown.qml -- device-type icons
  headphones: 0xe2a6, // ph-headphones (also reused for earbuds -- no
  // dedicated Phosphor earbuds glyph)
  mouse: 0xe33a, // ph-mouse
  keyboard: 0xe2d8, // ph-keyboard
  "device-mobile": 0xe1e0, // ph-device-mobile (phone)
  question: 0xe3e8, // ph-question (unknown device)

  // NetworkDropdown.qml
  broadcast: 0xe0f2, // ph-broadcast (hotspot active)

  // AudioDropdown.qml
  microphone: 0xe326, // ph-microphone (source unmuted)
  "microphone-slash": 0xe328, // ph-microphone-slash (source muted)
  usb: 0xe956, // ph-usb (USB audio interface card icon)

  // LauncherPanel.qml -- category chips + item icons
  "rocket-launch": 0xe3fe, // ph-rocket-launch (launch category)
  "sidebar-simple": 0xec24, // ph-sidebar-simple (panels category)
  "toggle-right": 0xe676, // ph-toggle-right (toggles category)
  camera: 0xe10e, // ph-camera (capture category)
  palette: 0xe6c8, // ph-palette (style category)
  function: 0xebe4, // ph-function (math category)
  "gear-six": 0xe272, // ph-gear-six (system category)
  "magnifying-glass": 0xe30c, // ph-magnifying-glass (search input)
  calculator: 0xe538, // ph-calculator (calculator result row)

  "terminal-window": 0xeae8, // ph-terminal-window (Terminal)
  globe: 0xe288, // ph-globe (Browser)
  folder: 0xe24a, // ph-folder (Files)
  code: 0xe1bc, // ph-code (Editor)
  "music-notes": 0xe340, // ph-music-notes (Music)
  "squares-four": 0xe464, // ph-squares-four (App launcher)

  "speaker-simple-high": 0xe450, // ph-speaker-simple-high (Audio panel)
  "battery-high": 0xe0c2, // ph-battery-high (Power panel)
  "calendar-blank": 0xe10a, // ph-calendar-blank (Calendar panel)

  "bell-slash": 0xe0d4, // ph-bell-slash (Do not disturb)
  "moon-stars": 0xe58e, // ph-moon-stars (Night light)
  coffee: 0xe1c2, // ph-coffee (Keep awake)
  "battery-plus": 0xe808, // ph-battery-plus (Charge limit)

  selection: 0xe69a, // ph-selection (Screenshot region)
  "app-window": 0xe5da, // ph-app-window (Screenshot window)
  monitor: 0xe32e, // ph-monitor (Screenshot screen)
  laptop: 0xe586, // ph-laptop (display modes)
  "check-circle": 0xe184, // ph-check-circle (display modes)
  record: 0xe3ee, // ph-record (Record region)
  eyedropper: 0xe568, // ph-eyedropper (Color picker)
  "text-aa": 0xe6ee, // ph-text-aa (Text from region / OCR)

  swatches: 0xe5b8, // ph-swatches (theme entries)
  image: 0xe2ca, // ph-image (Next wallpaper)
  "sliders-horizontal": 0xe434, // ph-sliders-horizontal (Edit bar config)

  info: 0xe2ce, // ph-info (About this system)
  "arrows-clockwise": 0xe094, // ph-arrows-clockwise (Update packages)
  "arrow-counter-clockwise": 0xe038, // ph-arrow-counter-clockwise (Reload shell)

  clipboard: 0xe196, // ph-clipboard (clipboard history entries)
  "clipboard-text": 0xe198, // ph-clipboard-text (clipboard category)
  smiley: 0xe436, // ph-smiley (emoji search results)
  "circle-half": 0xe18c, // ph-circle-half (monochrome toggle)
  sparkle: 0xe6a2, // ph-sparkle (eye candy toggle)
  "hard-drives": 0xe2a0, // ph-hard-drives (ssh category, tagged "servers")
  key: 0xe2d6, // ph-key (new ssh key action, SshKeygenModal.qml header)
  "arrows-left-right": 0xe0a0, // ph-arrows-left-right (convert category/results)
  trash: 0xe4a6,

  // lock/ -- lock screen (media transport, password field, power buttons)
  "skip-back": 0xe5a4, // ph-skip-back (media prev)
  "skip-forward": 0xe5a6, // ph-skip-forward (media next)
  play: 0xe3d0, // ph-play (media toggle, paused state)
  pause: 0xe39e, // ph-pause (media toggle, playing state)
  "lock-simple": 0xe308, // ph-lock-simple (password field prefix icon)
  "lock-simple-open": 0xe30a, // ph-lock-simple-open (auth success state)
  eye: 0xe220, // ph-eye (show password)
  "eye-slash": 0xe224, // ph-eye-slash (hide password)
  "arrow-right": 0xe06c, // ph-arrow-right (password submit button)
  fingerprint: 0xe23e, // ph-fingerprint (fingerprint button)
  users: 0xe4d6, // ph-users (switch-user button)
  "caret-left": 0xe138, // ph-caret-left (session switcher prev)
  "caret-right": 0xe13a, // ph-caret-right (session switcher next)
  "arrow-fat-up": 0xe52e, // ph-arrow-fat-up (caps-lock warning)
  check: 0xe182, // ph-check (auth success status line)
  x: 0xe4f6, // ph-x (auth error status line)
  "circle-notch": 0xeb44, // ph-circle-notch ("checking..." status line)

  // powermenu/ -- PowerMenu.qml
  // lan/ (network map) and the launcher's power tab
  "speaker-hifi": 0xea08, // ph-speaker-hifi
  "thermometer-simple": 0xe5cc, // ph-thermometer-simple
  "lightbulb": 0xe2dc, // ph-lightbulb
  "graph": 0xeb58, // ph-graph
  "shield-warning": 0xe412, // ph-shield-warning
  "arrows-out-line-horizontal": 0xe534, // ph-arrows-out-line-horizontal
  "sign-out": 0xe42a, // ph-sign-out (log out tile)
  warning: 0xe4e0, // ph-warning (armed/countdown status line)

  // notifications/ -- Bell.qml, NotificationsDropdown.qml, toast stack
  "bell-simple": 0xe0d0, // ph-bell-simple (idle bell button)
  "bell-simple-ringing": 0xe5ea, // ph-bell-simple-ringing (unread bell button)
  "bell-simple-slash": 0xe0d2, // ph-bell-simple-slash (dnd bell button)
  "bell-simple-z": 0xe5ec, // ph-bell-simple-z (dropdown empty state)
  "speaker-simple-slash": 0xe456, // ph-speaker-simple-slash (muted-app tag)
  "arrow-bend-up-left": 0xe024, // ph-arrow-bend-up-left (inline reply)

  // Osd.qml -- volume/brightness/media OSD
  "sun-dim": 0xe474, // ph-sun-dim (low brightness)

  // widgets/ServerStatus.qml
  memory: 0xe9c4, // ph-memory (ram usage row)
  "desktop-tower": 0xe562, // ph-desktop-tower (widget header icon)

  // widgets/ -- desktop widgets (weather, calendar, kanban)
  sun: 0xe472, // ph-sun (clear)
  moon: 0xe330, // ph-moon (clear, night)
  cloud: 0xe1aa, // ph-cloud (overcast)
  "cloud-sun": 0xe540, // ph-cloud-sun (partly cloudy, day)
  "cloud-moon": 0xe53e, // ph-cloud-moon (partly cloudy, night)
  "cloud-rain": 0xe1b4, // ph-cloud-rain
  "cloud-snow": 0xe1b8, // ph-cloud-snow
  "cloud-lightning": 0xe1b2, // ph-cloud-lightning (thunderstorm)
  "cloud-fog": 0xe53c, // ph-cloud-fog
  "cloud-slash": 0xe1b6, // ph-cloud-slash (weather fetch failed)
  drop: 0xe210, // ph-drop (humidity / precipitation)
  wind: 0xe5d2, // ph-wind
  "map-pin": 0xe316, // ph-map-pin (location)
  "arrow-clockwise": 0xe036, // ph-arrow-clockwise (refresh)
  plus: 0xe3d4, // ph-plus (new kanban card)
  "pencil-simple": 0xe3b4, // ph-pencil-simple (edit card)

  // polkit/ -- authentication dialog + result toast
  package: 0xe390, // ph-package (pkexec requests)
  "x-circle": 0xe4f8, // ph-x-circle (dismissed toast)
  "gear-six": 0xe272, // ph-gear-six (systemd / system settings requests)

  // screenshare/ -- screen share picker
  screencast: 0xe404, // ph-screencast (picker header / requester tile)

  // dropdowns/EthernetView.qml -- ethernet interface rows
  "tree-structure": 0xe67c, // ph-tree-structure (vlan)
  plug: 0xe946, // ph-plug (usb adapter)
  plugs: 0xeb56, // ph-plugs (other)
  "plugs-connected": 0xeb5a, // ph-plugs-connected
  "globe-simple": 0xe28e, // ph-globe-simple (carries internet)

  // notifications/NotificationsBackend.qml iconFor() -- per-app glyphs
  "discord-logo": 0xe61a,
  "download-simple": 0xe20c,
  "warning-octagon": 0xe4e4,
  "chat-circle-text": 0xe16e,
  "envelope-simple": 0xe218,
  "steam-logo": 0xead4,
  "battery-warning": 0xe0c8,
  "cloud-check": 0xe1b0,
  "music-note": 0xe33c,
  "spotify-logo": 0xe66e,
  "telegram-logo": 0xe5bc,
  "shield-check": 0xe40c,
  "bell-ringing": 0xe5e8,
  "wifi-slash": 0xe4f2,
  usb: 0xe956,

  // displays/CastBackend.qml -- cast device icons
  "television-simple": 0xeae6,
  "projector-screen": 0xe658,
  television: 0xe754,
  "apple-logo": 0xe516,
  "stop-circle": 0xe46e,

  // island/ -- live-activity island sources and cards
  printer: 0xe3dc,
  stop: 0xe46c,
  pulse: 0xe000,
  timer: 0xe492,
  "arrow-square-out": 0xe5de,

  // modes/ -- automatic modes (island chip, launcher)
  "graduation-cap": 0xe62c,
  "game-controller": 0xe26e,
  brain: 0xe74e,

  // desktop/ -- context-aware desktop (mode chip, cards)
  "sun-horizon": 0xe5b6,
  "chalkboard-teacher": 0xe600,
  target: 0xe47c,
  "push-pin": 0xe3e2,
  kanban: 0xeb54,
  broom: 0xec54,
  "paper-plane-tilt": 0xe398,
  "battery-low": 0xe0c4,
  thermometer: 0xe5c6,

  // system jobs (island card, launcher generations)
  "lock-key": 0xe2fe,
  circle: 0xe18a,
  minus: 0xe32a,
  "clock-counter-clockwise": 0xe1a0,
  "arrow-u-up-left": 0xe08a,
  copy: 0xe1ca,
  "arrow-left": 0xe058,
  funnel: 0xe266,
  "arrow-down": 0xe03e,
  "git-commit": 0xe27a,

  // du/ -- disk usage modal
  "chart-pie-slice": 0xe15a,
  "arrow-elbow-left-up": 0xe04c,
  scroll: 0xeb7a,

  // themes/ -- ThemesModal.qml's apply sequence
  clock: 0xe19a, // ph-clock
  circle: 0xe18a, // ph-circle
  power: 0xe3da, // ph-power
};

function icon(name) {
  const cp = codepoints[name];
  if (cp === undefined) {
    console.warn("Phosphor.icon: unknown icon name '" + name + "'");
    return "";
  }
  return String.fromCharCode(cp);
}
