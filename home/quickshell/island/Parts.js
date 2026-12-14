.pragma library

// Live-activity island: palette, motion tokens and "part" constructors.
//
// A row in the island is a list of groups; a group is a list of parts laid out
// 5 px apart (one chip), groups sit 8 px apart. Sources describe what they show
// with these plain objects and IslandPart.qml draws them, so a source never
// builds QML itself. Design source: example/Pill Board.dc.html (the `K` kit).

// One Dark defaults -- IslandEngine.qml overwrites these with the active
// palette via setPalette() as soon as it loads. A `.pragma library` script
// can't `import` a QML singleton itself (confirmed live: a parse error,
// "Unexpected token `import'"), so the palette comes in through this setter
// from a real QML file instead, rather than this file reading Pal directly.
const C = {
  bg: "#282c34", sf: "#404754", fg: "#abb2bf", mu: "#5c6370",
  red: "#ef596f", err: "#f44747", or: "#d19a66", ye: "#e5c07b",
  gr: "#89ca78", cy: "#2bbac5", bl: "#61afef", pu: "#d55fde",
  // Region picker defaults: 62 % shade over the screen, 6 % purple inside the box.
  dimColor: "#9e282c34", fillColor: "#0fd55fde",
};
function setPalette(p) { Object.assign(C, p); }

// `coel-ask-screen color=<name>`: the region box and the answer tooltip.
const accents = { low_contrast: "#00000000", blue: C.bl, green: C.gr, red: C.red, yellow: C.ye, orange: C.or, cyan: C.cy, purple: C.pu };

function accent(name) { return accents[name] || C.pu; }
// The shade over the screen while picking a region: per colour, all at the
// same opacity (9e) so a selection in progress always shows. Purple (the
// default) and unknown names keep the mockup's neutral dim.
const dims = { low_contrast: "#00000000" };
const fills = { low_contrast: "#00000000" };
function dimColor(name) { return dims[name] || C.dimColor; }
function fillColor(name) { return fills[name] || C.fillColor; }

// Motion tokens, verbatim from the board (easing.bezierCurve wants the
// trailing 1, 1). morph: shape size/position. exit: content out. enter: in.
const morph = [0.2, 0, 0, 1, 1, 1];
const exit = [0.4, 0, 1, 1, 1, 1];
const enter = [0, 0, 0.2, 1, 1, 1];

function icon(name, color, size, fill) {
  return { k: "icon", name: name, color: color || C.fg, size: size || 14, fill: !!fill };
}
// maxWidth > 0 elides; 0 = natural width.
function text(s, color, size, maxWidth) {
  return { k: "text", s: String(s), color: color || C.fg, size: size || 13, maxWidth: maxWidth || 0 };
}
function muted(s, size, maxWidth) { return text(s, C.mu, size, maxWidth); }
function ring(pct, color, size) { return { k: "ring", p: pct, color: color || C.cy, size: size || 14 }; }
// A turning circle-notch; still when eye candy is off.
function spin(color, size) { return { k: "spin", color: color || C.bl, size: size || 13 }; }
function eq(color, on) { return { k: "eq", color: color || C.gr, on: on !== false }; }
function dot(color, size, blink) { return { k: "dot", color: color || C.fg, size: size || 7, blink: !!blink }; }
// A small camera frame, h tall; its width follows the camera's aspect (w is ignored).
// src "" draws the placeholder plate.
function thumb(w, h, src) { return { k: "thumb", w: w, h: h, src: src || "" }; }
function space(w) { return { k: "space", w: w }; }

// Each part its own group (glance / interrupt rows: 8 px between everything).
function spread(parts) { return parts.map(p => [p]); }
