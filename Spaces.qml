import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import "Logic.js" as Logic

// Spaces: a Leopard-style grid overview of each monitor's workspaces, built on
// Hyprland's IPC and Lua config instead of linking into Hyprland.
// One SpacesScreen per monitor draws the grid; this object owns what they share
// (settings, colors, the window list), routes input to them, and talks to
// Hyprland.
Item {
  id: root

  // Set by the shell's plugin loader; Spaces doesn't use them.
  property var shell: null
  property var manifest: null

  // Optional settings in ~/.config/omarchy/spaces.json; see README.md.
  property var settings: ({})
  readonly property var gestureSettings: settings.gestures && typeof settings.gestures === "object"
    ? settings.gestures : {}

  // Grid shape: rows, cols and loop come from settings (3x3, no wrap by
  // default); gaps and borders are fixed. A monitor's block holds ten
  // workspaces, so the grid fits in ten.
  readonly property int slots: 10
  readonly property var grid: Logic.gridOf(settings, slots)
  readonly property int cols: grid.cols
  readonly property int rows: grid.rows
  // Workspaces the grid shows; a short last row leaves spots empty.
  readonly property int cells: Logic.gridCells(rows, cols, slots)
  readonly property bool loop: settings.loop === true
  readonly property real gap: 8
  readonly property real borderSize: 4

  // Touchpad gestures: openFingers up/down open and close the grid under the
  // fingers, moveFingers slide between workspaces while it is closed.
  // Distances are touchpad units for a full open, or for one monitor width of
  // slide. Off unless settings turn them on, because Omarchy's default
  // gestures use the same fingers.
  readonly property bool gesturesEnabled: gestureSettings.enabled === true
  readonly property int openFingers: Logic.intSetting(gestureSettings.openFingers, 3, 2, 5)
  readonly property int moveFingers: Logic.intSetting(gestureSettings.moveFingers, 4, 2, 5)
  readonly property real openDistance: Logic.numberSetting(gestureSettings.openDistance, 300)
  readonly property real moveDistance: Logic.numberSetting(gestureSettings.moveDistance, 300)
  // true: swiping up opens and down closes.
  readonly property bool openPositive: gestureSettings.openPositive !== false

  // Hyprland look and timing, read at load and after every config reload.
  property color activeBorder: "#ff89b4fa"
  property color inactiveBorder: "#aa595959"
  property int animationMs: 0
  property var animationCurve: [0, 0.75, 0.15, 1, 1, 1]
  // How Hyprland animates a window sliding into a new spot.
  property int moveMs: 0
  property var moveCurve: [0, 0.75, 0.15, 1, 1, 1]

  readonly property string home: Quickshell.env("HOME")
  readonly property string stateHome: Quickshell.env("XDG_STATE_HOME") || home + "/.local/state"
  readonly property string configHome: Quickshell.env("XDG_CONFIG_HOME") || home + "/.config"
  property string wallpaper: ""
  // Connector -> workspace block, from Omarchy's state file.
  property var blocks: ({})

  // Whether any screen is showing. Read from the screens themselves, so a
  // monitor that goes away while open can't leave a stale "open" behind.
  readonly property bool opened: {
    var list = screens.instances
    for (var i = 0; i < list.length; i++)
      if (list[i].phase !== "closed") return true
    return false
  }
  // The screen that takes the keyboard: the focused one when Spaces opened.
  property string keyScreen: ""
  onOpenedChanged: if (!opened) { keyScreen = ""; dragAddress = "" }

  // Address of the window being dragged; its preview follows the pointer.
  property string dragAddress: ""

  // The screen and kind of the touchpad gesture in progress.
  property string gestureScreen: ""
  property string gestureKind: ""

  // Called by the shell for `omarchy-shell shell summon|toggle <id> '<json>'`.
  // The payload may name a mode: {"mode": "cursor"}; anything else opens all.
  function open(payloadJson) {
    var mode = "all"
    try { mode = JSON.parse(payloadJson || "{}").mode || "all" } catch (e) {}
    show(mode)
  }

  function close() {
    closeAll(-1)
  }

  // Toggle: close everything if any monitor is open; otherwise open every
  // monitor ("all") or only the focused one ("cursor").
  function toggle(mode) {
    if (opened) closeAll(-1)
    else show(mode)
  }

  // Fresh window positions, monitor info and wallpaper for an opening screen.
  function prepareOpen() {
    Hyprland.refreshToplevels()
    Hyprland.refreshMonitors()
    wallpaperProbe.running = true
  }

  // "cursor" opens the focused monitor; any other mode opens all, as in toggle.
  function show(mode) {
    if (opened) return
    prepareOpen()
    keyScreen = focusedScreenName()
    var list = screens.instances
    for (var i = 0; i < list.length; i++)
      if (mode !== "cursor" || list[i].screenName === keyScreen) list[i].open()
  }

  // Close every screen; the one that committed lands on target, the rest on
  // their own active workspace.
  function closeAll(target, fromScreen) {
    var list = screens.instances
    for (var i = 0; i < list.length; i++)
      list[i].close(list[i].screenName === fromScreen ? target : -1)
    dragAddress = ""
  }

  // A screen opening for a gesture; it takes the keyboard if nothing else is open.
  function gestureOpening(name) {
    if (!opened) keyScreen = name
    prepareOpen()
  }

  // A gesture event from the hl.gesture callbacks installed below. The
  // gesture belongs to the monitor that was focused when it started, and
  // every later event goes to that same screen.
  function handleGestureEvent(data) {
    if (!gesturesEnabled) return
    var ev = Logic.parseGestureEvent(data)
    if (!ev) return

    if (ev.phase === "start") {
      // A gesture whose end never arrived is cancelled before a new one starts.
      if (gestureScreen !== "") endGesture(true)
      gestureScreen = focusedScreenName()
      gestureKind = ev.kind
    } else if (ev.kind !== gestureKind) {
      return
    }

    var s = screenNamed(gestureScreen)
    if (!s) { clearGesture(); return }

    if (ev.phase === "end") {
      endGesture(ev.cancelled)
      return
    }
    gestureWatchdog.restart()
    if (ev.phase === "start") s.gestureStart(ev.kind, ev.dx, ev.dy)
    else s.gestureUpdate(ev.kind, ev.dx, ev.dy)
  }

  function endGesture(cancelled) {
    var s = screenNamed(gestureScreen)
    var kind = gestureKind
    clearGesture()
    if (s) s.gestureEnd(kind, cancelled)
  }

  function clearGesture() {
    gestureWatchdog.stop()
    gestureScreen = ""
    gestureKind = ""
  }

  // Swipe events come many times a second; silence this long means the end
  // was lost, so the gesture is cancelled rather than left half open.
  Timer {
    id: gestureWatchdog
    interval: 2000
    onTriggered: root.endGesture(true)
  }

  function focusedScreenName() {
    var monitor = Hyprland.focusedMonitor
    return monitor ? monitor.name : ""
  }

  function screenNamed(name) {
    var list = screens.instances
    for (var i = 0; i < list.length; i++)
      if (list[i].screenName === name) return list[i]
    return null
  }

  // Runs Lua built by Logic.js, which checks every value it writes into it.
  function dispatch(lua) {
    if (lua) Hyprland.dispatch(lua)
  }

  // Windows per workspace id, from Hyprland's IPC view of every client, only
  // while the overview is open. Each screen diffs this into its own previews.
  readonly property var windowsByWorkspace: {
    if (!opened) return {}
    var grouped = {}
    var list = Hyprland.toplevels.values
    for (var i = 0; i < list.length; i++) {
      var t = list[i]
      var ipc = t.lastIpcObject
      if (!ipc || !ipc.workspace || ipc.hidden || !ipc.at || !ipc.size) continue
      var id = ipc.workspace.id
      if (!(id > 0) || !Logic.isAddress(ipc.address)) continue
      var monitor = t.monitor
      if (!grouped[id]) grouped[id] = []
      grouped[id].push({
        address: ipc.address,
        toplevel: t.wayland,
        x: ipc.at[0] - (monitor ? monitor.x : 0),
        y: ipc.at[1] - (monitor ? monitor.y : 0),
        width: ipc.size[0],
        height: ipc.size[1],
        floating: ipc.floating === true,
        focusHistoryID: ipc.focusHistoryID === undefined ? 0 : ipc.focusHistoryID
      })
    }
    for (var key in grouped) grouped[key] = Logic.stackOrder(grouped[key])
    return grouped
  }

  // Refresh window positions as windows open, close and move while the grid
  // is up; read gesture events and config reloads at any time.
  Connections {
    target: Hyprland
    function onRawEvent(event) {
      var name = event.name
      if (name === "custom") {
        root.handleGestureEvent(String(event.data))
      } else if (name === "configreloaded") {
        // A reload drops what Spaces added to Hyprland; add it back.
        settingsProbe.running = true
        noAnimRule.running = true
        root.installGestures()
      } else if (root.opened && (name === "openwindow" || name === "closewindow" || name === "movewindow"
        || name === "movewindowv2" || name === "changefloatingmode" || name === "fullscreen")) {
        root.refreshWindows()
      }
    }
  }

  // Read window positions again shortly, and once more a little later: a
  // dispatch is asynchronous, and some changes (a swap) send no event at all.
  function refreshWindows() {
    refreshTimer.restart()
    lateRefreshTimer.restart()
  }
  Timer {
    id: refreshTimer
    interval: 30
    onTriggered: Hyprland.refreshToplevels()
  }
  Timer {
    id: lateRefreshTimer
    interval: 200
    onTriggered: Hyprland.refreshToplevels()
  }

  // Only a file Spaces could read (or one that isn't there yet) is written
  // back, so a hand edit with a typo is never overwritten.
  property bool settingsWritable: false
  // Why spaces.json was ignored, for the check command; "" when it loaded.
  property string settingsProblem: ""

  // The grid command: save the new size, and when the grid shrinks, move the
  // windows it would hide into its last workspace first.
  // Returns what it did, or why it didn't, for the terminal.
  function setGrid(spec) {
    var size = Logic.gridSize(spec)
    if (!size) return "Unknown grid size " + JSON.stringify(spec) + "; use one of " + Logic.GRID_SIZES.join(", ")
    if (!settingsWritable) return "Fix spaces.json before changing the grid: " + settingsProblem
    var nextCells = Logic.gridCells(size.rows, size.cols, slots)
    if (nextCells < cells) dispatch(Logic.shrinkGridLua(nextCells, slots))
    var next = Object.assign({}, settings, { rows: size.rows, cols: size.cols })
    settings = next
    settingsFile.setText(JSON.stringify(next, null, 2) + "\n")
    return Logic.gridReport(next, slots)
  }

  // The check command: the grid spaces.json gives, and what Spaces changed.
  function checkSettings() {
    if (settingsProblem) return "spaces.json ignored, using defaults: " + settingsProblem + "\n" + Logic.gridReport({}, slots)
    return Logic.gridReport(settings, slots)
  }

  FileView {
    id: settingsFile
    path: root.configHome + "/omarchy/spaces.json"
    watchChanges: true
    printErrors: false
    // Write in place, so a spaces.json that is a symlink (into dotfiles, say)
    // stays one.
    atomicWrites: false
    onFileChanged: reload()
    onLoaded: {
      var result = Logic.parseSettings(text())
      if (result.problem) console.warn("Spaces: ignoring spaces.json:", result.problem)
      root.settings = result.settings
      root.settingsWritable = result.problem === ""
      root.settingsProblem = result.problem
    }
    // A missing file is created on the first grid change; any other error
    // (permissions, a directory) means the file is left alone.
    onLoadFailed: function(error) {
      var missing = error === FileViewError.FileNotFound
      root.settings = {}
      root.settingsWritable = missing
      root.settingsProblem = missing ? "" : "it can't be read (" + FileViewError.toString(error) + ")"
    }
    onSaveFailed: function(error) { console.warn("Spaces: couldn't save spaces.json:", FileViewError.toString(error)) }
  }

  // Omarchy keeps each monitor's block in a state file, as the bar reads it.
  FileView {
    path: root.stateHome + "/omarchy/monitors/workspaces"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: root.blocks = Logic.parseBlocks(text())
    onLoadFailed: root.blocks = ({})
  }

  // The wallpaper is a symlink that Omarchy swaps; resolve it on every open so
  // the image cache never shows a stale one. A video wallpaper leaves the
  // cells black.
  Process {
    id: wallpaperProbe
    command: ["readlink", "-f", root.stateHome + "/omarchy/current/background"]
    stdout: StdioCollector {
      onStreamFinished: {
        var path = text.trim()
        root.wallpaper = Logic.isImagePath(path) ? Logic.fileUrl(path) : ""
      }
    }
  }

  // Hyprland fades every new layer surface in (layersIn), which reads as lag
  // on an overview that should just appear. Omarchy turns that off for its own
  // overlays (default/hypr/apps/omarchy-shell.lua); Spaces does the same for
  // its surface. Lua globals outlive a shell restart and a config reload
  // clears them, so _G.spaces_layer_rule adds the rule once per config.
  Process {
    id: noAnimRule
    running: true
    command: ["hyprctl", "eval", "if not _G.spaces_layer_rule then "
      + "hl.layer_rule({ match = { namespace = \"^spaces$\" }, no_anim = true, animation = \"none\" }) "
      + "_G.spaces_layer_rule = true end"]
  }

  // The touchpad gestures (Lua built by Logic.gestureLua from the clamped
  // finger counts). Hyprland keeps a gesture until its config reloads, so
  // turning gestures off takes a `hyprctl reload`.
  readonly property string gestureLua: Logic.gestureLua(openFingers, moveFingers) || ""

  // Settings change several properties at once; install once, after the last
  // of them, and again if an install is still running.
  function installGestures() {
    if (gesturesEnabled && gestureLua) gestureTimer.restart()
  }
  Timer {
    id: gestureTimer
    interval: 50
    onTriggered: {
      if (gestureInstall.running) restart()
      else gestureInstall.running = true
    }
  }

  // Settings load after startup, so install when they turn gestures on.
  onGesturesEnabledChanged: installGestures()
  onOpenFingersChanged: installGestures()
  onMoveFingersChanged: installGestures()

  Process {
    id: gestureInstall
    command: ["hyprctl", "eval", root.gestureLua]
    stdout: StdioCollector {
      onStreamFinished: {
        var out = text.trim()
        if (out === "ok") return
        // Spaces unsets its own gestures first, so a refusal means another
        // gesture, such as Omarchy's defaults, holds those fingers.
        console.warn("Spaces: Hyprland refused a gesture (another gesture holds those fingers; "
          + "set omarchy_default_gestures = false): " + out.slice(-160))
      }
    }
  }

  // Border colors and the animations come from Hyprland. The command is a
  // fixed string. `hyprctl animations` reports each animation as enabled even
  // when animations:enabled turns them all off, so that is read too.
  Process {
    id: settingsProbe
    running: true
    command: ["sh", "-c", "hyprctl getoption general:col.active_border; echo ---; "
      + "hyprctl getoption general:col.inactive_border; echo ---; hyprctl animations -j; echo ---; "
      + "hyprctl getoption animations:enabled -j"]
    stdout: StdioCollector {
      onStreamFinished: {
        var parts = text.split("---\n")
        if (parts.length < 4) return
        root.activeBorder = Logic.hyprColor(parts[0], "#ff89b4fa")
        root.inactiveBorder = Logic.hyprColor(parts[1], "#aa595959")
        try {
          var anims = JSON.parse(parts[2])
          var on = Logic.animationsEnabled(parts[3])
          root.animationMs = on ? Logic.animationMs(anims, "workspaces") : 0
          root.animationCurve = Logic.bezierOf(anims, "workspaces")
          root.moveMs = on ? Logic.animationMs(anims, "windowsMove") : 0
          root.moveCurve = Logic.bezierOf(anims, "windowsMove")
        } catch (e) {
          root.animationMs = 0
          root.moveMs = 0
        }
      }
    }
  }

  Variants {
    id: screens
    model: Quickshell.screens.filter(s => s.name && s.name !== "FALLBACK")

    SpacesScreen {
      spaces: root
    }
  }

  // Hyprland binds: hl.dsp.global("spaces:toggle") and "spaces:toggle-cursor".
  GlobalShortcut {
    appid: "spaces"
    name: "toggle"
    description: "Toggle Spaces on every monitor"
    onPressed: root.toggle("all")
  }

  GlobalShortcut {
    appid: "spaces"
    name: "toggle-cursor"
    description: "Toggle Spaces on the focused monitor"
    onPressed: root.toggle("cursor")
  }

  // omarchy-shell spaces <fn> ...: the grid's actions, plus isOpen and debug
  // for scripts and bug reports (see README.md).
  IpcHandler {
    target: "spaces"

    function toggle(mode: string): void { root.toggle(mode) }
    function open(mode: string): void { root.show(mode) }
    function close(): void { root.closeAll(-1) }
    function select(direction: string): void {
      var s = root.screenNamed(root.keyScreen)
      if (s) s.select(direction)
    }
    function commit(): void {
      var s = root.screenNamed(root.keyScreen)
      if (s) s.commit(-1)
    }
    function grid(size: string): string { return root.setGrid(size) }
    function check(): string { return root.checkSettings() }
    function isOpen(): bool { return root.opened }
    function debug(): string {
      var list = screens.instances
      var out = []
      for (var i = 0; i < list.length; i++) out.push(list[i].debugState())
      return JSON.stringify({ opened: root.opened, keyScreen: root.keyScreen, gestureScreen: root.gestureScreen,
        grid: root.grid, gesturesEnabled: root.gesturesEnabled, animationMs: root.animationMs, moveMs: root.moveMs, wallpaper: root.wallpaper,
        blocks: root.blocks, screens: out })
    }
  }
}
