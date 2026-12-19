.pragma library

// The network map's arithmetic and wording: where a device sits, what it is
// called, which devices a filter keeps. Pure, so tests/quickshell/lan.test.js
// runs it in Node. A device is a row of modules/lan/coel_lan.py:
// { mac, ip, short, vendor, ping, first, up, you, gw, priv, label, name, src, wol, new }.

var VENDOR_ICON = {
  "TP-Link": "share-network", Synology: "hard-drives", Intel: "laptop", "Raspberry Pi": "cpu", ASRock: "hard-drives",
  "Bambu Lab": "cube", Brother: "printer", Sonos: "speaker-hifi", Google: "television-simple", Espressif: "plug",
  ecobee: "thermometer-simple", "Tuya Smart": "lightbulb", "Micro-Star": "desktop-tower", Valve: "game-controller",
  Apple: "apple-logo"
};

// Longest first, so "Hewlett Packard Enterprise" can't be taken for "HP".
function vendorIcon(vendor) {
  if (VENDOR_ICON[vendor]) return VENDOR_ICON[vendor];
  var keys = Object.keys(VENDOR_ICON);
  for (var i = 0; i < keys.length; i++) if (vendor.toLowerCase().indexOf(keys[i].toLowerCase()) === 0) return VENDOR_ICON[keys[i]];
  return "question";
}

function label(h) { return h.label || h.name || ""; }
function shown(h) { return label(h) || h.vendor || "private device"; }
function icon(h) { return h.you ? "laptop" : h.priv ? "device-mobile" : vendorIcon(h.vendor || ""); }
function gone(h) { return !h.up; }

// Where a name came from, for the card: "yours", "from mdns", or nothing.
function source(h) {
  if (h.label) return "yours";
  if (h.you || !h.name) return "";
  return "from " + h.src;
}

// Distance from the centre: log of the round-trip time, R0 at 0 ms to R1 at 60.
function radius(ms, r0, r1) { return r0 + Math.log(1 + Math.max(0, ms)) / Math.log(61) * (r1 - r0); }

// Everything but this computer, in address order, each given an angle (even
// spacing, a gap at the top for the ring labels) and a spot. A device that is
// not here now keeps the ping it last answered with, so it keeps its place.
function place(hosts, cx, cy, r0, r1) {
  var L = hosts.filter(function (h) { return !h.you; });
  var n = L.length;
  return L.map(function (h, i) {
    var a = 18 + (n > 1 ? i / (n - 1) : 0.5) * 324;
    var r = radius(h.ping, r0, r1);
    var th = a * Math.PI / 180;
    return { h: h, a: a, r: r, ux: Math.sin(th), uy: -Math.cos(th), x: cx + r * Math.sin(th), y: cy - r * Math.cos(th) };
  });
}

// A node is drawn once the sweep arm has passed its angle.
function found(p, sweeping, arm) { return !sweeping || p.a <= arm; }

function matches(h, filter) {
  var f = (filter || "").toLowerCase();
  if (!f) return true;
  return [shown(h), h.short, h.ip, h.vendor, h.mac].join(" ").toLowerCase().indexOf(f) >= 0;
}

// The list's order and the j/k order: devices that are up, then those that are not.
function order(hosts, filter) {
  var L = hosts.filter(function (h) { return matches(h, filter); });
  return L.filter(function (h) { return !gone(h); }).concat(L.filter(gone));
}

// Moving d places from the selected mac, staying inside the list.
function step(hosts, filter, mac, d) {
  var L = order(hosts, filter);
  if (!L.length) return mac;
  var i = L.findIndex(function (h) { return h.mac === mac; });
  return L[Math.max(0, Math.min(L.length - 1, (i < 0 ? 0 : i + d)))].mac;
}

var MONTHS = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"];

// "today 14:02", "yesterday", "dec 12", "mar 2025": when something was last or first seen.
function when(ts, now) {
  if (!ts) return "—";
  var d = new Date(ts * 1000), t = new Date(now * 1000);
  var day = function (x) { return new Date(x.getFullYear(), x.getMonth(), x.getDate()).getTime(); };
  var days = Math.round((day(t) - day(d)) / 86400000);
  var hm = ("0" + d.getHours()).slice(-2) + ":" + ("0" + d.getMinutes()).slice(-2);
  if (days <= 0) return "today " + hm;
  if (days === 1) return "yesterday";
  if (d.getFullYear() === t.getFullYear() && days < 180) return MONTHS[d.getMonth()] + " " + d.getDate();
  return MONTHS[d.getMonth()] + " " + d.getFullYear();
}

function ago(ts, now) {
  if (!ts) return "never";
  var s = Math.max(0, now - ts);
  if (s < 60) return "just now";
  if (s < 3600) return Math.floor(s / 60) + " min ago";
  if (s < 86400) return Math.floor(s / 3600) + (s < 7200 ? " hour ago" : " hours ago");
  return Math.floor(s / 86400) + (s < 172800 ? " day ago" : " days ago");
}
