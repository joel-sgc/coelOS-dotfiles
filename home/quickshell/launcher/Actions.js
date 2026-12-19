.pragma library

// What a launcher row does, in one word (the tag on search results and the
// footer's ⏎ hint), and which program a launch row starts, so search lists
// a program once.

var TOGGLES = ["dnd", "awake", "micmute", "monochrome", "eyecandy"];
var OPENERS = ["sshKeygen", "fpEnroll", "fpRemove", "jobPurge", "jobGenerations", "diskUsage", "netMap"];

function verb(it) {
  if (!it) return "run";
  if (it.shareFix) return "run";
  if (it.shareToggle || TOGGLES.indexOf(it.id) >= 0) return "toggle";
  if (it.share !== undefined) return "share";
  if (it.genNumber !== undefined || it.modeSet) return "switch";
  if (it.sshHost !== undefined) return "ssh";
  if (it.clipboardLine !== undefined || it.emojiChar || it.calc || it.conv) return "copy";
  if (it.fill) return "try";
  if (it.bangPending || it.cat === "search") return "web";
  if (it.panel || it.shortcut || OPENERS.indexOf(it.id) >= 0 || it.cat === "applications" || it.app) return "open";
  return "run";
}

// The program a command line starts: "ghostty -e micro" is micro.
function program(argv) {
  if (!argv || !argv.length) return "";
  const own = argv.length > 2 && base(argv[0]) === "ghostty" && argv[1] === "-e" ? argv[2] : argv[0];
  return base(own);
}

function base(path) {
  return path.slice(path.lastIndexOf("/") + 1);
}

function appProgram(app) {
  return program(app.terminal ? ["ghostty", "-e"].concat(app.argv) : app.argv);
}

// { program: [shortcut labels] } for the shortcuts an installed app covers.
// Such a shortcut is left out of search and its app also answers to the label.
function aliases(shortcuts, apps) {
  const out = {};
  for (const s of shortcuts) {
    const p = program(s.command);
    if (apps.some(a => appProgram(a) === p)) (out[p] = out[p] || []).push(s.label);
  }
  return out;
}
