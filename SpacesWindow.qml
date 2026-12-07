import QtQuick
import Quickshell.Wayland
import qs.Commons as Commons
import "Logic.js" as Logic

// One window's preview, kept for as long as the window exists while the
// overview is open. When the window moves to another workspace or changes size
// this same preview slides there with Hyprland's windowsMove animation instead
// of being rebuilt (a new preview is blank until its first frame lands, which
// flickers).
Item {
  id: view

  required property var overview
  required property string address
  required property int workspaceId
  required property real wx
  required property real wy
  required property real ww
  required property real wh
  required property int stack

  readonly property var spaces: overview.spaces
  readonly property var cell: overview.cellXY(workspaceId)
  readonly property bool dragging: spaces.dragAddress === address
  readonly property real zoom: overview.zoomScale
  // 0 when Hyprland's windowsMove animation or Omarchy's animations are off.
  readonly property int moveMs: Commons.Style.duration(spaces.moveMs)

  // Where the preview is drawn now: its cell (fractional while sliding between
  // cells) and its spot on the monitor, in monitor pixels.
  property real cellX: 0
  property real cellY: 0
  property real lx: 0
  property real ly: 0
  property real lw: 0
  property real lh: 0
  property bool placed: false

  readonly property var box: overview.fit
    ? Logic.cellBox(overview.fit, overview.screenW, overview.screenH, cellX, cellY, zoom, overview.shiftX, overview.shiftY)
    : { x: 0, y: 0, w: 0, h: 0 }

  visible: cell !== null
  x: box.x
  y: box.y
  width: box.w
  height: box.h
  // Clipped to its cell, except while it is carried or crossing to another cell.
  clip: !dragging && !slide.running
  z: dragging ? 1000 : stack

  // Slide from where the preview is now to where Hyprland puts the window.
  function settle(animate) {
    var to = cell
    if (!to) return
    landFallback.stop()
    slide.stop()
    if (!animate || moveMs <= 0) {
      // A new size still needs fresh captures, even without a slide.
      if (placed && (ww !== lw || wh !== lh)) { followResize(); fresh.restart() }
      cellX = to.x; cellY = to.y; lx = wx; ly = wy; lw = ww; lh = wh
      return
    }
    toCellX.to = to.x; toCellY.to = to.y
    toX.to = wx; toY.to = wy; toW.to = ww; toH.to = wh
    if (ww !== lw || wh !== lh) followResize()
    slide.start()
    fresh.restart()
  }

  // A model update sets several fields one after another; slide once, after
  // the last of them.
  function settleSoon() { if (placed) settleTimer.restart() }
  Timer {
    id: settleTimer
    interval: 0
    onTriggered: view.settle(true)
  }
  onCellChanged: settleSoon()
  onWxChanged: settleSoon()
  onWyChanged: settleSoon()
  onWwChanged: settleSoon()
  onWhChanged: settleSoon()
  Component.onCompleted: { settle(false); placed = true; fresh.restart() }

  // Dropped at (gx, gy) in screen coordinates over cell `at`: start from
  // there, then slide into the spot Hyprland gives the window. When a move
  // was sent, wait for Hyprland to say where the window went.
  function land(at, gx, gy, moveSent) {
    slide.stop()
    var b = Logic.cellBox(overview.fit, overview.screenW, overview.screenH, at.x, at.y, zoom, overview.shiftX, overview.shiftY)
    cellX = at.x; cellY = at.y
    lx = (gx - b.x) / zoom; ly = (gy - b.y) / zoom
    followResize()
    if (moveSent) landFallback.restart()
    else settle(true)
  }

  // Hyprland never answered (the move was refused or changed nothing).
  Timer {
    id: landFallback
    interval: 300
    onTriggered: view.settle(true)
  }

  component SlideAnimation: NumberAnimation {
    target: view
    duration: view.moveMs
    easing.type: Easing.Bezier
    easing.bezierCurve: view.spaces.moveCurve
  }
  ParallelAnimation {
    id: slide
    SlideAnimation { id: toCellX; property: "cellX" }
    SlideAnimation { id: toCellY; property: "cellY" }
    SlideAnimation { id: toX; property: "lx" }
    SlideAnimation { id: toY; property: "ly" }
    SlideAnimation { id: toW; property: "lw" }
    SlideAnimation { id: toH; property: "lh" }
  }

  // Hyprland sizes a capture's buffer when the capture starts, so a window
  // that changes size goes on being drawn into its old size. While it
  // resizes, the capture starts over every few frames to follow it, and once
  // more at its final size; the cover underneath hides each restart.
  function followResize() {
    // A new size gets a full set of retries, even if an older one used them up.
    capture.retries = 0
    resizing.restart()
    resizeDone.restart()
  }
  Timer {
    id: resizing
    interval: 60
    repeat: true
    onTriggered: capture.restart()
  }
  Timer {
    id: resizeDone
    interval: view.moveMs + 50
    onTriggered: {
      resizing.stop()
      capture.restart()
      fresh.restart()
    }
  }

  // A new preview, or one whose window just moved or resized, stays live for
  // a moment. Hyprland lets a window on a hidden workspace redraw only while
  // something captures it, so a single capture can catch it still drawn at
  // its old size; this waits for the redraw. After that, windows on hidden
  // workspaces keep their last frame.
  Timer {
    id: fresh
    interval: view.moveMs + 1000
  }

  // The last frame the preview showed, kept under the capture to cover the
  // moments it is empty while starting over. Sized to the window's final
  // size in the open grid, in device pixels, so it is sharp without holding a
  // full-size copy, and isn't reallocated on every frame of a zoom or slide.
  ShaderEffectSource {
    readonly property real dpr: view.overview.modelData.devicePixelRatio || 1
    readonly property real gridScale: view.overview.fit ? view.overview.fit.scale : 1
    x: capture.x
    y: capture.y
    width: capture.width
    height: capture.height
    sourceItem: capture
    live: capture.hasContent
    textureSize: Qt.size(Math.ceil(view.ww * gridScale * dpr), Math.ceil(view.wh * gridScale * dpr))
    hideSource: false
    smooth: true
  }

  ScreencopyView {
    id: capture
    property bool restarting: false
    property int retries: 0

    x: view.dragging ? view.overview.pointerX - view.overview.grabX * view.zoom - view.x : view.lx * view.zoom
    y: view.dragging ? view.overview.pointerY - view.overview.grabY * view.zoom - view.y : view.ly * view.zoom
    width: view.lw * view.zoom
    height: view.lh * view.zoom
    captureSource: restarting ? null : (view.overview.toplevelOf[view.address] || null)
    live: view.workspaceId === view.overview.activeId || view.dragging || fresh.running
    paintCursor: false

    // A new capture context: Quickshell drops the old one when the source goes.
    function restart() {
      restarting = true
      restarting = false
    }

    onHasContentChanged: if (hasContent) retries = 0

    // Hyprland refuses frames while a window changes size, and the capture
    // shows nothing until it starts over: try again once the resize is over,
    // then a couple more times in case it was still settling.
    Timer {
      interval: capture.retries === 0 ? view.moveMs + 100 : 500
      running: !capture.hasContent && !resizing.running && capture.retries < 3
      repeat: true
      onTriggered: {
        capture.retries++
        capture.restart()
      }
    }
  }

  // Not named state(): every Item already has a `state` property.
  function debugState() {
    return { address: address, workspace: workspaceId, size: [ww, wh], hasContent: capture.hasContent, live: capture.live }
  }
}
