import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import qs.Commons as Commons
import "Logic.js" as Logic

// One monitor's overview: a black backdrop and a rows x cols grid of that
// monitor's workspaces, zooming out of the active one when it opens and into
// the chosen one when it closes (instantly when Hyprland's workspaces animation
// is off).
PanelWindow {
  id: win

  required property var modelData
  required property var spaces

  readonly property string screenName: modelData.name
  readonly property var monitor: Hyprland.monitorFor(modelData)
  readonly property real screenW: modelData.width
  readonly property real screenH: modelData.height
  readonly property var fit: Logic.fitGrid(screenW, screenH, spaces.rows, spaces.cols, spaces.gap)

  readonly property int activeId: monitor && monitor.activeWorkspace ? monitor.activeWorkspace.id : -1
  // This monitor's block; until Hyprland writes the file, the block of the
  // workspace it shows.
  readonly property int block: {
    var known = spaces.blocks[screenName]
    if (known !== undefined) return known
    return activeId > 0 ? Math.floor((activeId - 1) / spaces.slots) : 0
  }

  // closed  -> nothing mapped
  // opening -> mapped; revealing or animating out to the grid (takes input)
  // open    -> the grid, taking mouse and keyboard
  // swiping -> following a touchpad open/close swipe (no input)
  // moving  -> following a touchpad slide between workspaces (no input)
  // closing -> animating into the chosen workspace
  property string phase: "closed"
  readonly property bool interactive: phase === "open" || phase === "opening"

  // Grid transform: cell scale and whole-grid shift, animated between the
  // zoomed-in workspace (scale 1) and the open grid (fit.scale).
  property real zoomScale: 1
  property real shiftX: 0
  property real shiftY: 0

  property int hoveredId: -1
  property int keyboardId: -1
  property bool hoverSuppressed: false
  property int closeTarget: -1
  readonly property int visualId: phase === "closing" && closeTarget > 0
    ? closeTarget
    : Logic.visualWorkspace(hoverSuppressed ? -1 : hoveredId, keyboardId, activeId)

  // Drag state: the window under the pointer when the drag button went down.
  property var dragWindow: null
  property int dragFromId: -1
  property real grabX: 0
  property real grabY: 0
  // Where the drag began, so a click that never moved doesn't count as a drop.
  property real pressX: 0
  property real pressY: 0
  property real pointerX: 0
  property real pointerY: 0
  property int pendingSelectId: -1

  // Touchpad gesture state (see Spaces.handleGestureEvent).
  property real swipeAmount: 0
  property bool swipeStartedOpen: false
  property var swipeClosedShift: ({ x: 0, y: 0 })

  // The overlay maps transparent so the first frame of the screen still sees
  // the real desktop (bar included); it shows itself once that still lands.
  property bool revealed: false
  readonly property var reserved: monitor && monitor.lastIpcObject && monitor.lastIpcObject.reserved
    ? monitor.lastIpcObject.reserved : [0, 0, 0, 0]

  screen: modelData
  visible: phase !== "closed"
  color: "transparent"
  anchors { top: true; left: true; right: true; bottom: true }
  exclusionMode: ExclusionMode.Ignore
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.namespace: "spaces"
  // Only an overview you can act on holds the keyboard; a swipe never does.
  WlrLayershell.keyboardFocus: interactive && spaces.keyScreen === screenName
    ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

  function cellXY(id) {
    return Logic.cellOf(id, block, spaces.slots, spaces.rows, spaces.cols)
  }

  // The workspace at cell (x, y), or -1 for an empty spot of a short last row.
  function idAt(x, y) {
    return Logic.workspaceId(block, spaces.slots, spaces.rows, spaces.cols, x, y)
  }

  // One entry per window on this monitor's grid, keyed by address and updated
  // in place, so each preview (SpacesWindow) lives as long as its window.
  ListModel { id: windowModel }
  property var toplevelOf: ({})

  function syncWindows() {
    var want = {}
    var tops = {}
    if (fit && visible) {
      for (var cy = 0; cy < spaces.rows; cy++) {
        for (var cx = 0; cx < spaces.cols; cx++) {
          var id = idAt(cx, cy)
          if (id < 0) continue
          var list = spaces.windowsByWorkspace[id] || []
          for (var j = 0; j < list.length; j++) {
            var w = list[j]
            want[w.address] = { address: w.address, workspaceId: id, wx: w.x, wy: w.y,
              ww: w.width, wh: w.height, stack: j }
            tops[w.address] = w.toplevel
          }
        }
      }
    }
    toplevelOf = tops
    for (var i = windowModel.count - 1; i >= 0; i--) {
      var current = windowModel.get(i)
      var next = want[current.address]
      if (!next) {
        windowModel.remove(i)
        continue
      }
      for (var key in next)
        if (current[key] !== next[key]) windowModel.setProperty(i, key, next[key])
      delete want[current.address]
    }
    for (var address in want) windowModel.append(want[address])
  }

  Connections {
    target: spaces
    function onWindowsByWorkspaceChanged() { win.syncWindows() }
  }
  onVisibleChanged: syncWindows()
  onBlockChanged: syncWindows()
  onFitChanged: {
    // A new grid size while the grid is open: fit the open grid to it.
    if (phase === "open" && fit) {
      zoomAnim.stop()
      zoomScale = fit.scale
      shiftX = 0
      shiftY = 0
    } else if (phase === "opening" && fit && zoomAnim.running) {
      animateTo(fit.scale, 0, 0)
    }
    // A highlight or drag may point at a workspace the new grid doesn't show.
    hoveredId = -1
    keyboardId = -1
    clearDrag()
    syncWindows()
  }

  function windowView(address) {
    for (var i = 0; i < windowLayer.count; i++) {
      var v = windowLayer.itemAt(i)
      if (v && v.address === address) return v
    }
    return null
  }

  readonly property var reservedStrips: {
    var r = reserved
    var out = []
    if (r[1] > 0) out.push(Qt.rect(0, 0, screenW, r[1]))
    if (r[3] > 0) out.push(Qt.rect(0, screenH - r[3], screenW, r[3]))
    if (r[0] > 0) out.push(Qt.rect(0, r[1], r[0], screenH - r[1] - r[3]))
    if (r[2] > 0) out.push(Qt.rect(screenW - r[2], r[1], r[2], screenH - r[1] - r[3]))
    return out
  }

  function clearDrag() {
    dragWindow = null
    pendingSelectId = -1
    spaces.dragAddress = ""
  }

  // Reset per-open state and map the overlay, transparent until its screen
  // still lands. Shared by the key/IPC open and the gestures.
  function beginOverlay() {
    zoomAnim.stop()
    hoveredId = -1
    keyboardId = -1
    hoverSuppressed = false
    closeTarget = -1
    clearDrag()
    revealed = false
    revealFallback.restart()
  }

  function open() {
    // A screen with no room for a grid never maps.
    if (!fit || phase !== "closed") return
    beginOverlay()
    phase = "opening"

    // Start zoomed into the active workspace when animating, so the reveal
    // matches the screen and the zoom out begins from it.
    var start = cellXY(activeId)
    if (start && spaces.animationMs > 0) {
      var shift = Logic.zoomShift(fit, screenW, screenH, start.x, start.y)
      zoomScale = 1
      shiftX = shift.x
      shiftY = shift.y
    } else {
      zoomScale = fit.scale
      shiftX = 0
      shiftY = 0
    }
    Qt.callLater(function() { keyCatcher.forceActiveFocus() })
  }

  function reveal() {
    if (revealed || phase === "closed" || phase === "closing") return
    revealFallback.stop()
    revealed = true
    // A gesture drives the transform itself; only a plain open animates here.
    if (phase !== "opening") return
    if (fit && zoomScale !== fit.scale) animateTo(fit.scale, 0, 0)
    else phase = "open"
  }

  // A capture that never arrives must not leave an invisible overlay up.
  Timer {
    id: revealFallback
    interval: 150
    onTriggered: win.reveal()
  }

  function gestureStart(kind, dx, dy) {
    if (!fit) return
    // A workspace outside the grid (10, a guest) has no cell to zoom from.
    var start = cellXY(activeId)
    if (!start) return
    var closedShift = Logic.zoomShift(fit, screenW, screenH, start.x, start.y)

    if (kind === "open") {
      var deltaY = spaces.openPositive ? dy : -dy
      var action = Logic.openSwipeStart(Math.abs(dy) >= Math.abs(dx), phase === "open", deltaY)
      if (action === "show" && phase === "closed") {
        spaces.gestureOpening(screenName)
        beginOverlay()
        swipeAmount = spaces.openDistance
        swipeStartedOpen = false
      } else if (action === "hide" && phase === "open") {
        zoomAnim.stop()
        clearDrag()
        swipeAmount = 0
        swipeStartedOpen = true
      } else {
        return
      }
      swipeClosedShift = closedShift
      phase = "swiping"
      gestureUpdate(kind, dx, dy)
    } else if (kind === "move" && phase === "closed") {
      spaces.gestureOpening(screenName)
      beginOverlay()
      zoomScale = 1
      shiftX = closedShift.x
      shiftY = closedShift.y
      phase = "moving"
      gestureUpdate(kind, dx, dy)
    }
  }

  function gestureUpdate(kind, dx, dy) {
    if (kind === "open" && phase === "swiping") {
      swipeAmount += spaces.openPositive ? dy : -dy
      var z = Logic.lerpZoom(fit, swipeClosedShift, Logic.openSwipeProgress(swipeAmount, spaces.openDistance))
      zoomScale = z.scale
      shiftX = z.x
      shiftY = z.y
    } else if (kind === "move" && phase === "moving") {
      var s = Logic.moveSwipeShift(fit, screenW, screenH, spaces.rows, spaces.cols,
        { x: shiftX, y: shiftY }, dx, dy, spaces.moveDistance)
      shiftX = s.x
      shiftY = s.y
    }
  }

  // A cancelled gesture (a finger lifted mid-swipe, or a lost end) goes back
  // to where it started.
  function gestureEnd(kind, cancelled) {
    if (kind === "open" && phase === "swiping") {
      var keep = cancelled ? swipeStartedOpen
        : Logic.openSwipeProgress(swipeAmount, spaces.openDistance) >= 0.5
      if (!keep) {
        phase = "open"
        close(-1)
        return
      }
      phase = "opening"
      if (spaces.animationMs > 0) {
        animateTo(fit.scale, 0, 0)
      } else {
        zoomScale = fit.scale
        shiftX = 0
        shiftY = 0
        phase = "open"
      }
      Qt.callLater(function() { keyCatcher.forceActiveFocus() })
    } else if (kind === "move" && phase === "moving") {
      var cell = cancelled ? cellXY(activeId)
        : Logic.nearestCell(fit, screenW, screenH, spaces.rows, spaces.cols, spaces.slots, { x: shiftX, y: shiftY })
      close(cell ? idAt(cell.x, cell.y) : -1)
    }
  }

  // Close into target, or into the active workspace when target is -1.
  function close(target) {
    if (phase === "closed" || phase === "closing") return
    clearDrag()
    closeTarget = target > 0 ? target : activeId
    if (target > 0 && target !== activeId)
      spaces.dispatch(Logic.focusWorkspaceLua(target, spaces.slots, screenName))
    // Its workspace is already showing: only move focus to this monitor, as
    // focusing the workspace again would bounce back with back_and_forth on.
    else if (target > 0 && Hyprland.focusedMonitor && Hyprland.focusedMonitor.name !== screenName)
      spaces.dispatch(Logic.focusMonitorLua(screenName))

    var end = cellXY(closeTarget)
    phase = "closing"
    if (end && fit && spaces.animationMs > 0) {
      var shift = Logic.zoomShift(fit, screenW, screenH, end.x, end.y)
      animateTo(1, shift.x, shift.y)
    } else {
      phase = "closed"
    }
  }

  function animateTo(scale, x, y) {
    zoomAnim.stop()
    scaleAnim.to = scale
    shiftXAnim.to = x
    shiftYAnim.to = y
    zoomAnim.start()
  }

  // Move the keyboard highlight one cell, or to a slot.
  function select(arg) {
    if (!interactive) return
    var current = keyboardId > 0 ? keyboardId : activeId
    var slot = parseInt(arg, 10)
    if (slot >= 1 && slot <= spaces.cells) {
      keyboardId = block * spaces.slots + slot
    } else {
      var from = cellXY(current) || { x: 0, y: 0 }
      var to = Logic.stepCell(from.x, from.y, arg, spaces.rows, spaces.cols, spaces.slots, spaces.loop)
      if (!to) return
      keyboardId = idAt(to.x, to.y)
    }
    hoverSuppressed = true
  }

  // Switch to the selected workspace and close.
  function commit(id) {
    if (!interactive) return
    var target = id > 0 ? id
      : keyboardId > 0 ? keyboardId
      : hoveredId > 0 && !hoverSuppressed ? hoveredId
      : activeId
    spaces.closeAll(target, screenName)
  }

  // The cell under a point in window coordinates, or null.
  function cellAtPoint(px, py) {
    if (!fit) return null
    for (var y = 0; y < spaces.rows; y++) {
      for (var x = 0; x < spaces.cols; x++) {
        if (idAt(x, y) < 0) continue
        var box = Logic.cellBox(fit, screenW, screenH, x, y, zoomScale, shiftX, shiftY)
        if (px >= box.x && px < box.x + box.w && py >= box.y && py < box.y + box.h)
          return { id: idAt(x, y), box: box }
      }
    }
    return null
  }

  // The topmost window drawn under a point, with the point in its own coordinates.
  function windowAtPoint(px, py, skipAddress) {
    var cell = cellAtPoint(px, py)
    if (!cell) return null
    var lx = (px - cell.box.x) / zoomScale
    var ly = (py - cell.box.y) / zoomScale
    var list = spaces.windowsByWorkspace[cell.id] || []
    for (var i = list.length - 1; i >= 0; i--) {
      var w = list[i]
      if (w.address === skipAddress) continue
      if (lx >= w.x && lx < w.x + w.width && ly >= w.y && ly < w.y + w.height)
        return { window: w, workspace: cell.id, localX: lx - w.x, localY: ly - w.y }
    }
    return null
  }

  // Drop the dragged window on the cell under the pointer. Its preview starts
  // from where it was let go and slides into the spot Hyprland gives it.
  // Where it lands:
  //   floating             exactly where it was dropped
  //   tiled, another cell  beside the window under the drop point
  //   tiled, same cell     swapped with the window it was dropped on
  function dropDrag(px, py) {
    var w = dragWindow
    var cell = w ? cellAtPoint(px, py) : null
    var workspace = cell && cell.id !== dragFromId ? cell.id : null
    var clicked = workspace === null && Math.abs(px - pressX) < 4 && Math.abs(py - pressY) < 4
    var lua = cell && !clicked ? Logic.moveWindowLua(w.address, dropOptions(w, cell, workspace, px, py)) : null

    // With a move on its way, the preview holds at the drop point until
    // Hyprland reports the new spot; sliding back first would bounce.
    var view = w ? windowView(w.address) : null
    var at = cellXY(cell ? cell.id : dragFromId)
    if (view && at) view.land(at, px - grabX * zoomScale, py - grabY * zoomScale, lua !== null)
    clearDrag()
    if (!lua) return
    spaces.dispatch(lua)
    spaces.refreshWindows()
  }

  function dropOptions(w, cell, workspace, px, py) {
    var opts = { workspace: workspace }
    var localX = (px - cell.box.x) / zoomScale
    var localY = (py - cell.box.y) / zoomScale
    if (w.floating) {
      if (monitor) { opts.x = monitor.x + localX - grabX; opts.y = monitor.y + localY - grabY }
    } else if (workspace !== null) {
      if (monitor) { opts.dropX = monitor.x + localX; opts.dropY = monitor.y + localY }
    } else {
      var under = windowAtPoint(px, py, w.address)
      if (under && !under.window.floating) opts.swapWith = under.window.address
    }
    return opts
  }

  component ZoomAnimation: NumberAnimation {
    target: win
    duration: Commons.Style.duration(spaces.animationMs)
    easing.type: Easing.Bezier
    easing.bezierCurve: spaces.animationCurve
  }
  ParallelAnimation {
    id: zoomAnim
    ZoomAnimation { id: scaleAnim; property: "zoomScale" }
    ZoomAnimation { id: shiftXAnim; property: "shiftX" }
    ZoomAnimation { id: shiftYAnim; property: "shiftY" }
    onFinished: {
      if (win.phase === "opening") win.phase = "open"
      else if (win.phase === "closing") win.phase = "closed"
    }
  }

  // A fresh still each time the overlay opens; hasContent turning true is the
  // signal that the frame is in.
  Loader {
    id: stillLoader
    active: win.phase !== "closed"
    sourceComponent: ScreencopyView {
      width: win.screenW
      height: win.screenH
      captureSource: win.modelData
      live: false
      paintCursor: false
      onHasContentChanged: if (hasContent) win.reveal()
    }
  }

  Item {
    id: content
    anchors.fill: parent
    opacity: win.revealed ? 1 : 0

    Rectangle {
      anchors.fill: parent
      color: "black"
    }

    // One cell per workspace in the grid, so the empty spots of a short last
    // row draw nothing.
    Repeater {
      model: win.fit ? spaces.cells : 0

      SpacesCell {
        required property int index
        readonly property var cell: win.cellXY(win.block * spaces.slots + index + 1) || ({ x: 0, y: 0 })
        readonly property var box: Logic.cellBox(win.fit, win.screenW, win.screenH, cell.x, cell.y,
          win.zoomScale, win.shiftX, win.shiftY)

        spaces: win.spaces
        workspaceId: win.block * spaces.slots + index + 1
        screenW: win.screenW
        screenH: win.screenH
        zoomScale: win.zoomScale
        live: win.visible
        selected: win.visualId === workspaceId
        x: box.x
        y: box.y
        width: box.w
        height: box.h
        // The workspace being entered or left draws over its neighbours.
        z: workspaceId === win.activeId || workspaceId === win.closeTarget ? 1 : 0
      }
    }

    // Every window, above the cells. The dragged one follows the pointer.
    Item {
      anchors.fill: parent
      z: 5

      Repeater {
        id: windowLayer
        model: windowModel

        SpacesWindow { overview: win }
      }
    }

    // The bar and other reserved strips, drawn in every cell from the still
    // taken as the overview opened, above the windows as Hyprland draws them.
    Repeater {
      model: win.fit && stillLoader.item && stillLoader.item.hasContent ? spaces.cells : 0

      Item {
        required property int index
        readonly property var cell: win.cellXY(win.block * spaces.slots + index + 1) || ({ x: 0, y: 0 })
        readonly property var box: Logic.cellBox(win.fit, win.screenW, win.screenH, cell.x, cell.y,
          win.zoomScale, win.shiftX, win.shiftY)
        z: 6
        x: box.x
        y: box.y
        width: box.w
        height: box.h
        clip: true

        Item {
          width: win.screenW
          height: win.screenH
          scale: win.zoomScale
          transformOrigin: Item.TopLeft

          Repeater {
            model: win.reservedStrips

            ShaderEffectSource {
              required property var modelData
              x: modelData.x
              y: modelData.y
              width: modelData.width
              height: modelData.height
              sourceItem: stillLoader.item
              sourceRect: modelData
              // Live so the strip picks up the still once it arrives; the
              // still never changes after that.
              live: true
              smooth: true
            }
          }
        }
      }
    }
  }

  MouseArea {
    anchors.fill: parent
    z: 20
    hoverEnabled: true
    acceptedButtons: Qt.LeftButton | Qt.RightButton
    property real lastX: -1
    property real lastY: -1

    onPositionChanged: function(event) {
      // A key press hides the hover highlight until the pointer really moves.
      if (event.x !== lastX || event.y !== lastY) {
        if (lastX >= 0) win.hoverSuppressed = false
        lastX = event.x
        lastY = event.y
      }
      win.pointerX = event.x
      win.pointerY = event.y
      if (!win.interactive) return
      // A pending right-click keeps the cell it was pressed on.
      if (win.pendingSelectId > 0) return
      var cell = win.cellAtPoint(event.x, event.y)
      win.hoveredId = cell ? cell.id : -1
    }

    onExited: if (win.pendingSelectId < 0 && !win.dragWindow) win.hoveredId = -1

    onPressed: function(event) {
      win.pointerX = event.x
      win.pointerY = event.y
      if (!win.interactive) return
      if (event.button === Qt.LeftButton) {
        var hit = win.windowAtPoint(event.x, event.y)
        if (!hit) return
        win.dragFromId = hit.workspace
        win.grabX = hit.localX
        win.grabY = hit.localY
        win.pressX = event.x
        win.pressY = event.y
        win.dragWindow = hit.window
        spaces.dragAddress = hit.window.address
      } else {
        var cell = win.cellAtPoint(event.x, event.y)
        win.pendingSelectId = cell ? cell.id : -1
        if (cell) win.hoveredId = cell.id
      }
    }

    onReleased: function(event) {
      if (event.button === Qt.LeftButton) {
        win.dropDrag(event.x, event.y)
      } else if (win.pendingSelectId > 0) {
        var id = win.pendingSelectId
        win.pendingSelectId = -1
        win.commit(id)
      }
    }

    // A grab taken away mid-drag (the compositor, a popup) drops nothing.
    onCanceled: win.clearDrag()
  }

  // Keys only reach the screen that holds the keyboard (spaces.keyScreen).
  Item {
    id: keyCatcher
    anchors.fill: parent
    focus: true

    Keys.onPressed: function(event) {
      var key = event.key
      if (key === Qt.Key_Escape) {
        spaces.closeAll(-1)
      } else if (key === Qt.Key_Return || key === Qt.Key_Enter) {
        win.commit(-1)
      } else if (key === Qt.Key_Left) {
        // The grid is never mirrored, so Left always means the cell to the left.
        win.select("left")
      } else if (key === Qt.Key_Right) {
        win.select("right")
      } else if (key === Qt.Key_Up) {
        win.select("up")
      } else if (key === Qt.Key_Down) {
        win.select("down")
      } else if (key >= Qt.Key_1 && key <= Qt.Key_9) {
        win.select(String(key - Qt.Key_0))
      } else if (key === Qt.Key_0) {
        // A grid of ten cells (2x5, 5x2, ...) picks the tenth with 0.
        win.select("10")
      } else {
        return
      }
      event.accepted = true
    }
  }

  function debugState() {
    var still = stillLoader.item
    return { name: screenName, phase: phase, revealed: revealed, block: block, activeId: activeId, selectedId: visualId,
      reserved: reserved, stillHasContent: !!(still && still.hasContent), scale: zoomScale,
      previews: previewStates() }
  }

  function previewStates() {
    var out = []
    for (var i = 0; i < windowLayer.count; i++) {
      var v = windowLayer.itemAt(i)
      if (v) out.push(v.debugState())
    }
    return out
  }
}
