.pragma library

// Pure logic for Spaces, shared by the QML and the tests (which load every
// top-level function in this file). Nothing here touches QML or Hyprland.

// The grid: monitor-shaped cells, a fixed gap around and between them, centred.

// How rows x cols monitor-shaped cells, with gap pixels between and around
// them, fit centred on a width x height monitor. null when nothing fits.
function fitGrid(width, height, rows, cols, gap) {
  if (!(width > 0) || !(height > 0) || !(rows > 0) || !(cols > 0) || !(gap >= 0)
    || gap > Math.min(width, height))
    return null

  var cellW = (width - gap * (cols + 1)) / cols
  var cellH = (height - gap * (rows + 1)) / rows
  if (cellW <= 0 || cellH <= 0) return null

  // Shrink one side so cells keep the monitor's aspect ratio, and centre the grid.
  var fit = { gap: gap, offsetX: 0, offsetY: 0, scale: 1 }
  var aspect = width / height
  if (cellH * aspect > cellW) {
    fit.offsetY = (cellH - cellW / aspect) * rows / 2
    fit.scale = cellW / width
  } else {
    fit.offsetX = (cellW - cellH * aspect) * cols / 2
    fit.scale = cellH * aspect / width
  }
  return fit
}

// Cell (x, y) of a fitted grid when cells are scale times the monitor size and
// the whole grid is shifted by (shiftX, shiftY).
function cellBox(fit, width, height, x, y, scale, shiftX, shiftY) {
  var w = width * scale
  var h = height * scale
  return {
    x: x * (w + fit.gap) + fit.gap + shiftX + fit.offsetX,
    y: y * (h + fit.gap) + fit.gap + shiftY + fit.offsetY,
    w: w,
    h: h
  }
}

// The grid shift that puts cell (x, y) exactly over the monitor at scale 1:
// where the overview starts when it opens and ends when it closes.
function zoomShift(fit, width, height, x, y) {
  var box = cellBox(fit, width, height, x, y, 1, 0, 0)
  return { x: -box.x, y: -box.y }
}

// Open-swipe progress in [0, 0.99]: 0 is the workspace, ~1 the open grid.
// swipeAmount counts down from openDistance as the fingers open the grid.
function openSwipeProgress(swipeAmount, openDistance) {
  return 1 - Math.min(Math.max(swipeAmount / openDistance, 0.01), 1)
}

// What a vertical swipe starting with deltaY does: "show", "hide" or "".
function openSwipeStart(vertical, active, deltaY) {
  if (!vertical) return ""
  if (!active && deltaY <= 0) return "show"
  if (active && deltaY > 0) return "hide"
  return ""
}

// The grid transform part way between the zoomed-in workspace (progress 0)
// and the open grid (progress 1).
function lerpZoom(fit, closedShift, progress) {
  return {
    scale: 1 + (fit.scale - 1) * progress,
    x: closedShift.x * (1 - progress),
    y: closedShift.y * (1 - progress)
  }
}

// A move swipe drags the full-size grid with the fingers: moveDistance of
// travel is one monitor width, and the grid stops at its first and last cells.
function moveSwipeShift(fit, width, height, rows, cols, shift, dx, dy, moveDistance) {
  var first = cellBox(fit, width, height, 0, 0, 1, 0, 0)
  var last = cellBox(fit, width, height, cols - 1, rows - 1, 1, 0, 0)
  var x = shift.x + dx / moveDistance * width
  var y = shift.y + dy / moveDistance * width
  return {
    x: Math.min(Math.max(x, -last.x), -first.x),
    y: Math.min(Math.max(y, -last.y), -first.y)
  }
}

// The cell whose zoomed-in position is closest to a grid shift at scale 1.
// Empty spots of a short last row don't count.
function nearestCell(fit, width, height, rows, cols, slots, shift) {
  var best = null, bestDist = Infinity
  for (var y = 0; y < rows; y++) {
    for (var x = 0; x < cols; x++) {
      if (cellIndex(x, y, rows, cols, slots) < 0) continue
      var box = cellBox(fit, width, height, x, y, 1, 0, 0)
      var dist = Math.pow(shift.x + box.x, 2) + Math.pow(shift.y + box.y, 2)
      if (dist < bestDist) { bestDist = dist; best = { x: x, y: y } }
    }
  }
  return best
}

// Omarchy gives every monitor a block of `slots` workspaces (1-10, 11-20, ...).
// The grid shows the first rows * cols of them, at most `slots`: a grid with
// more spots than that (3 rows of 4 for ten) leaves its last row short.
function gridCells(rows, cols, slots) {
  return Math.min(rows * cols, slots)
}

// How far a short last row is moved right to sit centred, in cells.
function lastRowOffset(rows, cols, slots) {
  var inLast = gridCells(rows, cols, slots) - (rows - 1) * cols
  return inLast < cols ? Math.floor((cols - inLast) / 2) : 0
}

// Index in the block of the workspace drawn at cell (x, y), or -1 when that
// spot is empty or off the grid.
function cellIndex(x, y, rows, cols, slots) {
  if (x < 0 || x >= cols || y < 0 || y >= rows) return -1
  if (y === rows - 1) x -= lastRowOffset(rows, cols, slots)
  var index = y * cols + x
  return x >= 0 && x < cols && index < gridCells(rows, cols, slots) ? index : -1
}

// The workspace id drawn at cell (x, y), or -1 for an empty spot.
function workspaceId(block, slots, rows, cols, x, y) {
  var index = cellIndex(x, y, rows, cols, slots)
  return index < 0 ? -1 : block * slots + index + 1
}

// Grid cell of a workspace id in a block, or null when it is not in the grid.
function cellOf(id, block, slots, rows, cols) {
  var index = id - block * slots - 1
  if (index < 0 || index >= gridCells(rows, cols, slots)) return null
  var y = Math.floor(index / cols)
  var x = index % cols + (y === rows - 1 ? lastRowOffset(rows, cols, slots) : 0)
  return { x: x, y: y }
}

// One arrow-key step that only lands on a cell with a workspace: up or down
// into a short row lands on its nearest cell, and left or right skips its
// empty spots (wrapping when loop is set). null when there is nowhere to go.
function stepCell(x, y, direction, rows, cols, slots, loop) {
  var to = step(x, y, direction, rows, cols, loop)
  for (var tries = 0; to && cellIndex(to.x, to.y, rows, cols, slots) < 0 && tries < cols; tries++) {
    if (direction === "up" || direction === "down") {
      for (var d = 1; d < cols; d++) {
        if (cellIndex(to.x - d, to.y, rows, cols, slots) >= 0) return { x: to.x - d, y: to.y }
        if (cellIndex(to.x + d, to.y, rows, cols, slots) >= 0) return { x: to.x + d, y: to.y }
      }
      return null
    }
    to = step(to.x, to.y, direction, rows, cols, loop)
  }
  return to && cellIndex(to.x, to.y, rows, cols, slots) >= 0 ? to : null
}

// One step up/down/left/right; wraps when loop is set, otherwise null at an edge.
function step(x, y, direction, rows, cols, loop) {
  var nx = x, ny = y
  if (direction === "left") nx--
  else if (direction === "right") nx++
  else if (direction === "up") ny--
  else if (direction === "down") ny++
  else return null

  if (loop) {
    nx = (nx + cols) % cols
    ny = (ny + rows) % rows
  } else if (nx < 0 || nx >= cols || ny < 0 || ny >= rows) {
    return null
  }
  return { x: nx, y: ny }
}

// The highlighted cell: the hovered one, else the keyboard's, else fallback.
function visualWorkspace(hovered, keyboard, fallback) {
  if (hovered > 0) return hovered
  if (keyboard > 0) return keyboard
  return fallback
}

// Draw order inside a cell: tiled windows first, then floating ones, with the
// most recently focused on top of each group.
function stackOrder(windows) {
  return windows.slice().sort(function(a, b) {
    var fa = a.floating ? 1 : 0, fb = b.floating ? 1 : 0
    if (fa !== fb) return fa - fb
    return b.focusHistoryID - a.focusHistoryID
  })
}

// Connector -> block from Omarchy's monitors/workspaces state file
// ("block<TAB>connector<TAB>identity" per line).
function parseBlocks(text) {
  var out = {}
  var lines = String(text || "").split(/\r?\n/)
  for (var i = 0; i < lines.length; i++) {
    var fields = lines[i].split("\t")
    if (fields.length >= 3 && fields[1] !== "" && fields[1] !== "FALLBACK" && /^\d+$/.test(fields[0]))
      out[fields[1]] = parseInt(fields[0], 10)
  }
  return out
}

// Hyprland's animation tree: a leaf that isn't set in the config takes its
// parent's settings, up to "global".
var ANIMATION_PARENTS = {
  windows: "global", windowsIn: "windows", windowsOut: "windows", windowsMove: "windows",
  layers: "global", fade: "global", border: "global", workspaces: "global"
}

// The animation entry Hyprland actually uses for name: its own when the
// config overrides it, otherwise the nearest ancestor's.
function resolveAnimation(animations, name) {
  var list = animations && animations[0] ? animations[0] : []
  var byName = {}
  for (var i = 0; i < list.length; i++) byName[list[i].name] = list[i]
  for (var n = name; n; n = ANIMATION_PARENTS[n]) {
    if (byName[n] && (byName[n].overridden || n === "global")) return byName[n]
  }
  return byName[name] || null
}

// Hyprland's animation speed is in units of 100 ms; 0 when it is off.
function animationMs(animations, name) {
  var anim = resolveAnimation(animations, name)
  if (!anim || !anim.enabled) return 0
  return Math.round(anim.speed * 100)
}

// Hyprland's global animations:enabled, from `hyprctl getoption -j`. Only a
// clear "off" turns animations off; anything unreadable leaves them on.
function animationsEnabled(json) {
  try {
    var option = JSON.parse(json)
    return !(option && (option.bool === false || option.int === 0))
  } catch (e) {
    return true
  }
}

// The bezier points of the curve that animation uses, as a QML bezierCurve.
function bezierOf(animations, name) {
  var anim = resolveAnimation(animations, name)
  var curveName = anim && anim.bezier ? anim.bezier : "default"
  var curves = animations && animations[1] ? animations[1] : []
  for (var j = 0; j < curves.length; j++)
    if (curves[j].name === curveName)
      return [curves[j].X0, curves[j].Y0, curves[j].X1, curves[j].Y1, 1, 1]
  return [0, 0.75, 0.15, 1, 1, 1]
}

// "ff89b4fa 0deg" or "0xff89b4fa" (Hyprland ARGB) to a "#aarrggbb" QML color.
// A gradient keeps its first color.
function hyprColor(text, fallback) {
  var match = String(text || "").match(/(?:0x)?([0-9a-fA-F]{8})/)
  return match ? "#" + match[1].toLowerCase() : fallback
}

// The text of spaces.json as { settings, problem }: the object it holds and "",
// or {} and why the file was ignored.
function parseSettings(text) {
  try {
    var parsed = JSON.parse(text)
    if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) return { settings: parsed, problem: "" }
    return { settings: {}, problem: "it must hold a JSON object" }
  } catch (e) {
    return { settings: {}, problem: "it isn't valid JSON (" + e + ")" }
  }
}

// Settings from spaces.json: a whole number in [min, max], else fallback.
function intSetting(value, fallback, min, max) {
  if (typeof value !== "number" && typeof value !== "string") return fallback
  if (!/^\s*-?\d+\s*$/.test(String(value))) return fallback
  var n = parseInt(value, 10)
  return n >= min && n <= max ? n : fallback
}

// The grid shape from spaces.json: rows and cols default to 3x3, and every row
// must hold at least one of a monitor's `slots` workspaces (so cols wins when
// both are too big).
function gridOf(settings, slots) {
  var s = settings || {}
  var cols = intSetting(s.cols, 3, 1, slots)
  var rows = Math.min(intSetting(s.rows, 3, 1, slots), Math.ceil(slots / cols))
  return { rows: rows, cols: cols }
}

// The grid sizes `omarchy-shell spaces grid` accepts, as "<rows>x<cols>". Omarchy gives each
// monitor ten workspaces, so 3x4 holds ten cells in rows of 4, 4 and 2.
var GRID_SIZES = ["2x2", "3x3", "2x5", "3x4"]

// { rows, cols } for one of GRID_SIZES, or null.
function gridSize(spec) {
  if (GRID_SIZES.indexOf(spec) === -1) return null
  var parts = spec.split("x")
  return { rows: parseInt(parts[0], 10), cols: parseInt(parts[1], 10) }
}

// What `omarchy-shell spaces check` prints: the grid spaces.json gives, then
// one line for each setting Spaces had to change to get there.
function gridReport(settings, slots) {
  var s = settings || {}
  var grid = gridOf(s, slots)
  var cells = gridCells(grid.rows, grid.cols, slots)
  var sizes = []
  for (var y = 0; y < grid.rows; y++) sizes.push(Math.min(grid.cols, cells - y * grid.cols))
  var lines = [grid.rows + " rows x " + grid.cols + " cols: " + sizes.join(" + ")
    + ", workspaces 1-" + cells + " on the first monitor"]
  var asked = function(name) {
    var value = s[name]
    if (value === undefined) return name + " not set: using 3"
    if (intSetting(value, null, 1, slots) === null)
      return name + " " + JSON.stringify(value) + " isn't a whole number from 1 to " + slots + ": using 3"
    return null
  }
  var colsNote = asked("cols"), rowsNote = asked("rows")
  if (colsNote) lines.push(colsNote)
  if (rowsNote) lines.push(rowsNote)
  var rows = intSetting(s.rows, 3, 1, slots)
  if (rows !== grid.rows)
    lines.push("rows " + rows + " -> " + grid.rows + ": " + grid.cols
      + " cols hold all " + slots + " workspaces in " + grid.rows + " rows")
  return lines.join("\n")
}

// Lua that moves every window on a workspace past the first `cells` of its
// monitor's block into the block's last cell, and follows to it if the
// focused monitor shows one of those workspaces, so a smaller grid still
// shows every window. null when an argument is not valid.
function shrinkGridLua(cells, slots) {
  var whole = function(n) { return typeof n === "number" && Math.floor(n) === n }
  if (!whole(slots) || slots < 1 || !whole(cells) || cells < 1 || cells > slots) return null
  var into = "local function into(id) local slot = (id - 1) % " + slots + " + 1 "
    + "if slot > " + cells + " then return id - slot + " + cells + " end end "
  return "(function() " + into
    + "for _, w in ipairs(hl.get_windows()) do "
    + "local to = w.workspace and w.workspace.id > 0 and into(w.workspace.id) "
    + "if to then hl.dispatch(hl.dsp.window.move({ workspace = tostring(to), follow = false, window = \"address:\" .. w.address })) end "
    + "end "
    + "local a = hl.get_active_workspace() "
    + "local to = a and a.id > 0 and into(a.id) "
    + "if to then hl.dispatch(hl.dsp.focus({ workspace = tostring(to) })) end "
    + "end)"
}

// Settings from spaces.json: a positive number, else fallback.
function numberSetting(value, fallback) {
  if (typeof value !== "number" && typeof value !== "string") return fallback
  var n = Number(value)
  return String(value).trim() !== "" && isFinite(n) && n > 0 ? n : fallback
}

// The values below go into Lua code that Hyprland runs, so each one is checked
// to be exactly what it should be before it is written into a string.

// A Hyprland window address, as its IPC reports it.
function isAddress(value) {
  return typeof value === "string" && /^0x[0-9a-fA-F]+$/.test(value)
}

// A monitor connector name such as DP-7 or HDMI-A-1.
function isMonitorName(value) {
  return typeof value === "string" && /^[A-Za-z0-9._-]+$/.test(value)
}

// Lua that focuses a monitor, or null for a name that isn't safe to quote.
function focusMonitorLua(monitorName) {
  return isMonitorName(monitorName) ? "hl.dsp.focus({ monitor = \"" + monitorName + "\" })" : null
}

function isWorkspaceId(value) {
  return typeof value === "number" && value > 0 && Math.floor(value) === value
}

// Lua that goes to workspace id on a monitor the way Omarchy's own keys and
// bar do (o.workspaces.focus focuses the monitor first and keeps the
// per-monitor blocks in order), or plainly when that helper isn't there.
// null when an argument is not valid.
function focusWorkspaceLua(id, slots, monitorName) {
  if (!isWorkspaceId(id) || !(slots > 0)) return null
  var plain = "hl.dsp.focus({ workspace = \"" + id + "\" })"
  if (!isMonitorName(monitorName)) return plain
  var slot = (id - 1) % slots + 1
  return "(o and o.workspaces and o.workspaces.focus and o.workspaces.focus(" + slot + ", \""
    + monitorName + "\")) or " + plain
}

// Lua for a window dropped in the grid, as one action so its steps can't run
// out of order (Hyprland runs a dispatched function). opts:
//   workspace     move it there
//   dropX, dropY  where it was dropped, in Hyprland's global coordinates: a
//                 tiled window moving to another workspace lands beside the
//                 window under that point, on the side the point is on, as
//                 Hyprland's own drag and drop does
//   x, y          put a floating window there
//   swapWith      trade places with this tiled window
// The cursor ends where it started. null when an argument is not valid or
// there is nothing to do.
function moveWindowLua(address, opts) {
  if (!isAddress(address)) return null
  var o = opts || {}
  var given = function(v) { return v !== null && v !== undefined }
  var target = "window = \"address:" + address + "\""
  var steps = []
  if (given(o.workspace)) {
    if (!isWorkspaceId(o.workspace)) return null
    var move = "hl.dispatch(hl.dsp.window.move({ workspace = \"" + o.workspace + "\", follow = false, " + target + " }))"
    if (given(o.dropX)) {
      if (!isFinite(o.dropX) || !isFinite(o.dropY)) return null
      // Dwindle splits the window under the cursor; split-follows-cursor
      // (force_split 0) just for this move picks the side too.
      steps.push("local fs = hl.get_config(\"dwindle.force_split\")")
      steps.push("if fs then hl.config({ dwindle = { force_split = 0 } }) end")
      // pcall so the setting is always put back, even if a step fails.
      steps.push("pcall(function() hl.dispatch(hl.dsp.cursor.move({ x = " + Math.round(o.dropX) + ", y = "
        + Math.round(o.dropY) + " })) " + move + " end)")
      steps.push("if fs then hl.config({ dwindle = { force_split = fs } }) end")
    } else {
      steps.push(move)
    }
  }
  if (given(o.x)) {
    if (!isFinite(o.x) || !isFinite(o.y)) return null
    steps.push("hl.dispatch(hl.dsp.window.move({ x = " + Math.round(o.x) + ", y = " + Math.round(o.y) + ", " + target + " }))")
  }
  if (given(o.swapWith)) {
    if (!isAddress(o.swapWith) || o.swapWith === address) return null
    steps.push("hl.dispatch(hl.dsp.window.swap({ " + target + ", target = \"address:" + o.swapWith + "\" }))")
  }
  if (!steps.length) return null
  // Hyprland warps the cursor to a swapped window, and the drop point moved
  // it on purpose; put it back.
  return "(function() local c = hl.get_cursor_pos() " + steps.join(" ")
    + " if c then hl.dispatch(hl.dsp.cursor.move({ x = c.x, y = c.y })) end end)"
}

// Lua that installs the touchpad gestures. Hyprland calls these callbacks on
// every swipe event, and they forward the motion to the shell as custom events
// on Hyprland's event socket (custom>>spaces:...; see parseGestureEvent).
// Hyprland keeps gestures (and Lua globals) across a shell restart, so a plain
// reinstall is refused. The Lua records what it installed in
// _G.spaces_gestures and unsets exactly that first; a config reload clears
// both, so the record never points at nothing. Each gesture installs on its
// own, so one that Hyprland refuses doesn't stop the other, and the refusals
// are reported together at the end. null unless both finger counts are whole
// numbers from 2 to 5.
function gestureLua(openFingers, moveFingers) {
  var fingers = function(n) { return typeof n === "number" && Math.floor(n) === n && n >= 2 && n <= 5 }
  if (!fingers(openFingers) || !fingers(moveFingers)) return null
  var forward = "local function spaces_forward(kind) return { "
    + "start = function(e) local d = e.delta or {} hl.dispatch(hl.dsp.event('spaces:' .. kind .. ':start:' .. (d.x or 0) .. ':' .. (d.y or 0))) end, "
    + "update = function(e) local d = e.delta or {} hl.dispatch(hl.dsp.event('spaces:' .. kind .. ':update:' .. (d.x or 0) .. ':' .. (d.y or 0))) end, "
    + "finish = function(e) hl.dispatch(hl.dsp.event('spaces:' .. kind .. ':end:' .. (e.cancelled and '1' or '0'))) end } end "
  return forward
    + "local prev = _G.spaces_gestures or {} "
    + "if prev.open then pcall(hl.gesture, { fingers = prev.open, direction = 'vertical', action = 'unset' }) end "
    + "if prev.move then pcall(hl.gesture, { fingers = prev.move, direction = 'swipe', action = 'unset' }) end "
    + "_G.spaces_gestures = {} "
    + "local spaces_errors = {} "
    + "local ok, err = pcall(hl.gesture, { fingers = " + openFingers + ", direction = 'vertical', action = spaces_forward('open') }) "
    + "if ok then _G.spaces_gestures.open = " + openFingers + " else spaces_errors[#spaces_errors + 1] = tostring(err) end "
    + "ok, err = pcall(hl.gesture, { fingers = " + moveFingers + ", direction = 'swipe', action = spaces_forward('move') }) "
    + "if ok then _G.spaces_gestures.move = " + moveFingers + " else spaces_errors[#spaces_errors + 1] = tostring(err) end "
    + "if #spaces_errors > 0 then error(table.concat(spaces_errors, '; ')) end"
}

// A file:// URL for an absolute path, with each segment escaped so #, ? and %
// in a file name stay part of the name.
function fileUrl(path) {
  if (typeof path !== "string" || path.charAt(0) !== "/") return ""
  return "file://" + path.split("/").map(encodeURIComponent).join("/")
}

// Only still images can be a wallpaper behind the cells.
function isImagePath(path) {
  return /\.(png|jpe?g|webp|bmp)$/i.test(String(path || ""))
}

// One gesture event from the hl.gesture callbacks, or null when malformed:
// "spaces:<open|move>:<start|update>:<dx>:<dy>" or "spaces:<open|move>:end:<0|1>".
function parseGestureEvent(data) {
  var parts = String(data || "").split(":")
  if (parts.length < 4 || parts[0] !== "spaces") return null
  var kind = parts[1], phase = parts[2]
  if (kind !== "open" && kind !== "move") return null
  if (phase === "end") return { kind: kind, phase: phase, cancelled: parts[3] === "1" }
  if (phase !== "start" && phase !== "update") return null
  var dx = parseFloat(parts[3]), dy = parseFloat(parts[4])
  return { kind: kind, phase: phase, dx: isFinite(dx) ? dx : 0, dy: isFinite(dy) ? dy : 0 }
}

