import Quickshell
import Quickshell.Wayland
import QtQuick
import "./widgets"

Scope {
  id: root
    
  // Was a bold 4px accent-blue outline, then a 1px flat #404754 --
  // that flat grey turned out to disappear entirely against wallpapers
  // close to the same color, which defeats the point (marking where the
  // screen edge is versus the desktop behind it). Semi-transparent white
  // lightens whatever's underneath instead of competing with a fixed
  // hue, so it stays visible regardless of wallpaper color.
  property int borderWidth: 4
  // Pal.text (near-white) lightened at low alpha, not a fixed hue -- same
  // reasoning as before: a flat palette color disappears against a
  // wallpaper close to it, but lightening whatever's underneath stays
  // visible regardless of wallpaper color.
  property color borderColor: Qt.alpha(Pal.text, 0.08)
  // A second, thin stroke traced right along the same rounded-rect edge
  // as the cutout, in a brighter shade than the translucent fill --
  // the fill alone is a soft wash that still fades gradually into
  // whatever's behind it rather than reading as a defined line; this
  // gives the frame an actual edge distinguishing it from the desktop.
  property color innerAccentColor: Qt.alpha(Pal.text, 0.13)
  property real innerAccentWidth: 1.5
  property int radius: Globals.eyeCandyOff ? 0 : 16
  property bool enabled: true
  property int barHeight: 36

  // Which screens this file has actually created a window for so far --
  // Panel.qml gates its own per-screen window creation on this (see its
  // own readyScreens property) instead of reacting to Quickshell.screens
  // directly. Both Border and Panel sit on the same WlrLayer.Top, where
  // stacking order within a layer is just "whichever surface the
  // compositor saw created later paints on top" -- reliable at initial
  // startup (both react to the same screens list at once, in declaration
  // order), but NOT reliable for a screen added later (a monitor
  // reconnect), since Border's and Panel's Variants are two independent
  // watchers of the same model with no guaranteed relative order between
  // them. Confirmed live via `hyprctl -j layers`: the primary monitor had
  // the correct [Border, Panel] order, the secondary had it backwards
  // ([Panel, Border], so Border painted over the bar) -- this makes the
  // order structurally guaranteed instead of raced, for every screen,
  // present at startup or added afterward.
  property var readyScreens: []

  // The ring is drawn as thin edge strips, one layer surface each, instead of
  // one transparent full-screen surface: a full-screen window costs ~13 MB per
  // buffer plus a full-size Canvas backing store, for a few pixels of actual
  // content. Each strip paints the slice of a virtual full-size picture that
  // falls under it (ox/oy), so the look is unchanged. The inner shadow is not
  // drawn here at all: it is baked into the wallpaper (coel-set-wallpaper in
  // home/wallpaper.nix).
  // The left and right strips run the full height (so they carry all four
  // rounded corners); the bottom one fits between them. The top edge is drawn
  // by the bar's own window (sysPanel/Panel.qml), which needs this file's
  // ringSpan as its inset.
  readonly property var ringParts: {
    const out = [];
    const screens = Quickshell.screens;
    for (let i = 0; i < screens.length; i++)
      for (const k of ["left", "right", "bottom"]) out.push({ screen: screens[i], side: k });
    return out;
  }
  // The ring's rounded corners fill up to `radius` past the straight band.
  readonly property int ringSpan: borderWidth + radius + 2

  Variants {
    model: root.ringParts

    delegate: Component {
      PanelWindow {
        id: ring
        required property var modelData
        screen: modelData.screen

        readonly property string side: modelData.side
        readonly property bool vert: side === "left" || side === "right"
        readonly property int span: root.ringSpan
        readonly property int top0: root.barHeight - root.borderWidth
        readonly property real vw: modelData.screen.width
        readonly property real vh: modelData.screen.height - top0
        readonly property real ox: side === "right" ? vw - span : side === "bottom" ? span : 0
        readonly property real oy: side === "bottom" ? vh - span : 0

        // A short delay, not an immediate Component.onCompleted -- that
        // only means this QML object finished constructing, which can
        // still land before the real Wayland layer-surface creation
        // request this window issues actually reaches the compositor
        // (the two aren't synchronous, and Quickshell doesn't expose a
        // QML-assignable "actually mapped" signal to gate on instead --
        // onExposed exists but is a C++-only method, confirmed live:
        // assigning it as `onExposed: {}` is a hard QML error, "Cannot
        // assign to non-existent property"). That gap is exactly why
        // gating readyScreens on onCompleted didn't fully close the race
        // it was meant to close: on a hot-reload there's little else
        // competing for the event loop, so onCompleted and the real
        // surface request landed close enough together for the order to
        // come out right every time that was tested, but on a real cold
        // external-monitor reconnect (more going on at once) the gap was
        // wide enough for Panel's own surface request -- already gated
        // on this screen appearing in readyScreens -- to still land
        // first. 120ms is a large margin for a local IPC round-trip, not
        // a measured minimum. One strip per screen reports (the left one);
        // the others are created in the same pass.
        Timer {
          interval: 120
          running: ring.side === "left"
          onTriggered: {
            if (root.readyScreens.indexOf(ring.modelData.screen) < 0) root.readyScreens = root.readyScreens.concat([ring.modelData.screen]);
          }
        }
        Component.onDestruction: {
          if (side === "left") root.readyScreens = root.readyScreens.filter(s => s !== modelData.screen);
        }

        anchors { top: side !== "bottom"; bottom: true; left: side !== "right"; right: side !== "left" }
        margins.top: side === "bottom" ? 0 : top0
        margins.left: side === "bottom" ? span : 0
        margins.right: side === "bottom" ? span : 0
        implicitWidth: span
        implicitHeight: span

        visible: root.enabled
        color: "transparent"

        // One layer below Panel.qml's own Overlay bar, so the bar and its
        // popups always render in front of this screen-edge frame.
        WlrLayershell.layer: WlrLayer.Top
        WlrLayershell.exclusionMode: ExclusionMode.Ignore
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        mask: Region { item: null }

        Canvas {
          id: frame
          anchors.fill: parent
          z: -1

          property int borderWidth: root.borderWidth
          property color borderColor: root.borderColor
          property color innerAccentColor: root.innerAccentColor
          property real innerAccentWidth: root.innerAccentWidth
          property int radius: Globals.eyeCandyOff ? 0 : root.radius
          // Strip's place in the virtual full-screen frame.
          property real vw: ring.vw
          property real vh: ring.vh
          property real ox: ring.ox
          property real oy: ring.oy

          onPaint: {
            var ctx = getContext("2d");
            ctx.reset();
            ctx.translate(-ox, -oy);

            // fill the whole area with the border color — square, flush edges
            ctx.fillStyle = borderColor;
            ctx.fillRect(0, 0, vw, vh);

            // cut a rounded rect out of the middle, revealing what's behind
            ctx.globalCompositeOperation = "destination-out";
            ctx.beginPath();
            // The top edge sits 1px lower than the sides: the bar covers the
            // first rows of this frame, so its line would show half as thick.
            var x = borderWidth, y = borderWidth + 1;
            var w = vw - borderWidth * 2, h = vh - borderWidth - y;
            var r = radius;

            ctx.moveTo(x + r, y);
            ctx.arcTo(x + w, y, x + w, y + h, r);
            ctx.arcTo(x + w, y + h, x, y + h, r);
            ctx.arcTo(x, y + h, x, y, r);
            ctx.arcTo(x, y, x + w, y, r);
            ctx.closePath();
            ctx.fill();

            // trace that same edge with a thin, brighter stroke -- back
            // to normal (additive) compositing first, "destination-out"
            // above would erase instead of draw
            ctx.globalCompositeOperation = "source-over";
            ctx.strokeStyle = innerAccentColor;
            ctx.lineWidth = innerAccentWidth;
            ctx.beginPath();
            ctx.moveTo(x + r, y);
            ctx.arcTo(x + w, y, x + w, y + h, r);
            ctx.arcTo(x + w, y + h, x, y + h, r);
            ctx.arcTo(x, y + h, x, y, r);
            ctx.arcTo(x, y, x + w, y, r);
            ctx.closePath();
            ctx.stroke();
          }

          // repaint whenever anything relevant changes
          onWidthChanged: requestPaint()
          onHeightChanged: requestPaint()
          onVwChanged: requestPaint()
          onVhChanged: requestPaint()
          onOxChanged: requestPaint()
          onOyChanged: requestPaint()
          onBorderWidthChanged: requestPaint()
          onBorderColorChanged: requestPaint()
          onInnerAccentColorChanged: requestPaint()
          onInnerAccentWidthChanged: requestPaint()
          onRadiusChanged: requestPaint()
        }
      }
    }
  }
}
