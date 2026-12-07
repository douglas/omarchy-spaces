import { expect, test } from "bun:test"
import { readFileSync } from "node:fs"

// Logic.js is a QML JavaScript library: drop its .pragma line and expose every
// top-level function, so a new one is available here without editing this list.
const source = readFileSync(new URL("../Logic.js", import.meta.url), "utf8").replace(/^\.pragma library\s*$/m, "")
const names = [...source.matchAll(/^function (\w+)\(/gm)].map(m => m[1])
const L = new Function(`${source}; return { ${names.join(", ")} }`)()

test("every Logic.js function is called in a test", () => {
  const tests = readFileSync(new URL(import.meta.url), "utf8")
  const untested = names.filter(name => !tests.includes(`L.${name}(`))
  expect(untested).toEqual([])
})

test("fitGrid centres a tall monitor's grid vertically", () => {
  const fit = L.fitGrid(1080, 1920, 3, 3, 8)
  const first = L.cellBox(fit, 1080, 1920, 0, 0, fit.scale, 0, 0)
  const last = L.cellBox(fit, 1080, 1920, 2, 2, fit.scale, 0, 0)
  expect(first.w / first.h).toBeCloseTo(1080 / 1920, 6)
  expect(first.x).toBeCloseTo(8, 6)
  expect(first.y).toBeCloseTo(1920 - (last.y + last.h), 6)
})

test("step wraps every direction when looping", () => {
  expect(L.step(2, 0, "right", 3, 3, true)).toEqual({ x: 0, y: 0 })
  expect(L.step(0, 0, "up", 3, 3, true)).toEqual({ x: 0, y: 2 })
  expect(L.step(0, 2, "down", 3, 3, true)).toEqual({ x: 0, y: 0 })
  expect(L.step(2, 2, "right", 3, 3, false)).toBeNull()
})

test("move swipe clamps at the last cell and on the vertical axis", () => {
  const fit = L.fitGrid(1920, 1080, 3, 3, 8)
  const last = L.zoomShift(fit, 1920, 1080, 2, 2)
  expect(L.moveSwipeShift(fit, 1920, 1080, 3, 3, last, -500, -500, 300)).toEqual(last)
  const top = L.zoomShift(fit, 1920, 1080, 1, 0)
  expect(L.moveSwipeShift(fit, 1920, 1080, 3, 3, top, 0, 400, 300).y).toBe(top.y)
  const down = L.moveSwipeShift(fit, 1920, 1080, 3, 3, top, 0, -150, 300)
  expect(L.nearestCell(fit, 1920, 1080, 3, 3, 10, down)).toEqual({ x: 1, y: 1 })
})

test("cellOf rejects ids before the block", () => {
  expect(L.cellOf(-3, 0, 10, 3, 3)).toBeNull()
  expect(L.cellOf(0, 0, 10, 3, 3)).toBeNull()
})

test("parseBlocks handles CRLF and ignores junk lines", () => {
  expect(L.parseBlocks("0\tDP-7\tLenovo\r\n-1\tHDMI-A-1\tx\n\n2\tDP-1\n x\tDP-2\tDell\n"))
    .toEqual({ "DP-7": 0 })
})

test("bezierOf follows the inherited global curve", () => {
  const anims = [[
    { name: "global", overridden: true, enabled: true, speed: 8, bezier: "quick" },
    { name: "workspaces", overridden: false, enabled: true, speed: 1, bezier: "default" },
  ], [{ name: "default", X0: 0, Y0: 0.75, X1: 0.15, Y1: 1 }, { name: "quick", X0: 0.15, Y0: 0, X1: 0.1, Y1: 1 }]]
  expect(L.bezierOf(anims, "workspaces")).toEqual([0.15, 0, 0.1, 1, 1, 1])
  expect(L.resolveAnimation(anims, "workspaces").name).toBe("global")
  expect(L.bezierOf([], "workspaces")).toEqual([0, 0.75, 0.15, 1, 1, 1])
})

test("settings parsing rejects the wrong types", () => {
  expect(L.intSetting(4, 3, 1, 10)).toBe(4)
  expect(L.intSetting("4", 3, 1, 10)).toBe(4)
  expect(L.intSetting(true, 3, 1, 10)).toBe(3)
  expect(L.intSetting("4.5", 3, 1, 10)).toBe(3)
  expect(L.intSetting(11, 3, 1, 10)).toBe(3)
  expect(L.intSetting(null, 3, 1, 10)).toBe(3)
  expect(L.numberSetting(250, 300)).toBe(250)
  expect(L.numberSetting(true, 300)).toBe(300)
  expect(L.numberSetting("", 300)).toBe(300)
  expect(L.numberSetting(-5, 300)).toBe(300)
})

test("parseSettings keeps a JSON object and says why anything else is ignored", () => {
  expect(L.parseSettings('{"rows": 2}')).toEqual({ settings: { rows: 2 }, problem: "" })
  expect(L.parseSettings("[1, 2]")).toEqual({ settings: {}, problem: "it must hold a JSON object" })
  expect(L.parseSettings("null").problem).toBe("it must hold a JSON object")
  const invalid = L.parseSettings("{rows: 2")
  expect(invalid.settings).toEqual({})
  expect(invalid.problem).toStartWith("it isn't valid JSON (")
})

test("Lua values are checked before they reach Hyprland", () => {
  expect(L.isAddress("0x5620b07cae00")).toBe(true)
  expect(L.isAddress("0x1\" }) os.exit() --")).toBe(false)
  expect(L.isMonitorName("HDMI-A-1")).toBe(true)
  expect(L.isMonitorName("DP-7\")")).toBe(false)
  expect(L.isWorkspaceId(12)).toBe(true)
  expect(L.isWorkspaceId(1.5)).toBe(false)
  expect(L.isWorkspaceId("3")).toBe(false)
})

test("focusMonitorLua quotes only safe monitor names", () => {
  expect(L.focusMonitorLua("DP-1")).toBe('hl.dsp.focus({ monitor = "DP-1" })')
  expect(L.focusMonitorLua('DP-1" }) os.exit() --')).toBeNull()
  expect(L.focusMonitorLua(undefined)).toBeNull()
})

test("focusWorkspaceLua uses Omarchy's per-monitor focus", () => {
  expect(L.focusWorkspaceLua(12, 10, "DP-7")).toBe(
    "(o and o.workspaces and o.workspaces.focus and o.workspaces.focus(2, \"DP-7\")) or hl.dsp.focus({ workspace = \"12\" })")
  expect(L.focusWorkspaceLua(3, 10, "bad\"name")).toBe("hl.dsp.focus({ workspace = \"3\" })")
  expect(L.focusWorkspaceLua(0, 10, "DP-7")).toBeNull()
})

test("gestureLua unsets its own gestures, then installs both", () => {
  const lua = L.gestureLua(3, 4)
  const unset = lua.indexOf("action = 'unset'")
  const open = lua.indexOf("fingers = 3, direction = 'vertical', action = spaces_forward('open')")
  const move = lua.indexOf("fingers = 4, direction = 'swipe', action = spaces_forward('move')")
  expect(unset).toBeGreaterThan(-1)
  expect(open).toBeGreaterThan(unset)
  expect(move).toBeGreaterThan(open)
})

test("gestureLua refuses finger counts that aren't 2 to 5", () => {
  expect(L.gestureLua(1, 4)).toBeNull()
  expect(L.gestureLua(3, 6)).toBeNull()
  expect(L.gestureLua(3.5, 4)).toBeNull()
  expect(L.gestureLua("3) os.exit(", 4)).toBeNull()
})

test("gridOf defaults to 3x3 and fits the grid in a monitor's slots", () => {
  expect(L.gridOf({}, 10)).toEqual({ rows: 3, cols: 3 })
  expect(L.gridOf({ rows: 2, cols: 5 }, 10)).toEqual({ rows: 2, cols: 5 })
  expect(L.gridOf({ rows: 4, cols: 4 }, 10)).toEqual({ rows: 3, cols: 4 })
  expect(L.gridOf({ rows: 3, cols: 5 }, 10)).toEqual({ rows: 2, cols: 5 })
  expect(L.gridOf(null, 10)).toEqual({ rows: 3, cols: 3 })
})

test("gridReport describes the grid and every setting it changed", () => {
  expect(L.gridReport({ rows: 3, cols: 3 }, 10)).toBe("3 rows x 3 cols: 3 + 3 + 3, workspaces 1-9 on the first monitor")
  expect(L.gridReport({ rows: 3, cols: 4 }, 10)).toBe("3 rows x 4 cols: 4 + 4 + 2, workspaces 1-10 on the first monitor")
  expect(L.gridReport({ rows: 5, cols: 3 }, 10)).toBe(
    "4 rows x 3 cols: 3 + 3 + 3 + 1, workspaces 1-10 on the first monitor\nrows 5 -> 4: 3 cols hold all 10 workspaces in 4 rows")
  expect(L.gridReport({ cols: "wide" }, 10)).toBe("3 rows x 3 cols: 3 + 3 + 3, workspaces 1-9 on the first monitor"
    + '\ncols "wide" isn\'t a whole number from 1 to 10: using 3\nrows not set: using 3')
  expect(L.gridReport({ rows: 0, cols: 5 }, 10)).toBe("2 rows x 5 cols: 5 + 5, workspaces 1-10 on the first monitor"
    + "\nrows 0 isn't a whole number from 1 to 10: using 3\nrows 3 -> 2: 5 cols hold all 10 workspaces in 2 rows")
})

test("gridSize accepts only the offered sizes", () => {
  expect(L.gridSize("2x2")).toEqual({ rows: 2, cols: 2 })
  expect(L.gridSize("2x5")).toEqual({ rows: 2, cols: 5 })
  expect(L.gridSize("4x4")).toBeNull()
  expect(L.gridSize("2x2; rm -rf ~")).toBeNull()
  expect(L.gridSize(undefined)).toBeNull()
})

test("shrinkGridLua moves windows past the grid into its last cell", () => {
  const lua = L.shrinkGridLua(4, 10)
  expect(lua).toContain("local slot = (id - 1) % 10 + 1 if slot > 4 then return id - slot + 4 end")
  expect(lua).toContain("follow = false")
  expect(lua).toContain("hl.dsp.focus")
  expect(L.shrinkGridLua(0, 10)).toBeNull()
  expect(L.shrinkGridLua(11, 10)).toBeNull()
  expect(L.shrinkGridLua("4 end os.exit() --", 10)).toBeNull()
})

test("moveWindowLua builds one action and refuses bad input", () => {
  const plain = L.moveWindowLua("0xab", { workspace: 4 })
  expect(plain).toContain('hl.dsp.window.move({ workspace = "4", follow = false, window = "address:0xab" })')
  expect(plain).toContain("hl.dsp.cursor.move({ x = c.x, y = c.y })")
  expect(plain).not.toContain("force_split")
  expect(L.moveWindowLua("0xab", { workspace: 4, x: 10.4, y: 20.6 })).toContain("x = 10, y = 21")
  expect(L.moveWindowLua("0xab", { x: 1, y: 2 })).not.toContain("workspace")
  expect(L.moveWindowLua("0xab", { x: NaN, y: 2 })).toBeNull()
  expect(L.moveWindowLua("nope", { workspace: 4 })).toBeNull()
  expect(L.moveWindowLua("0xab", {})).toBeNull()
  expect(L.moveWindowLua("0xab", { workspace: "4; os.exit()" })).toBeNull()
})

test("moveWindowLua drops beside the window under the cursor", () => {
  const lua = L.moveWindowLua("0xab", { workspace: 2, dropX: 2400.6, dropY: 300 })
  expect(lua).toContain("hl.config({ dwindle = { force_split = 0 } })")
  expect(lua.indexOf("cursor.move({ x = 2401, y = 300 })")).toBeLessThan(lua.indexOf("window.move"))
  expect(lua).toContain("pcall(function() hl.dispatch(hl.dsp.cursor.move({ x = 2401, y = 300 })) hl.dispatch(hl.dsp.window.move(")
  expect(lua).toContain("hl.config({ dwindle = { force_split = fs } })")
  expect(L.moveWindowLua("0xab", { workspace: 2, dropX: Infinity, dropY: 1 })).toBeNull()
  expect(L.moveWindowLua("0xab", { dropX: 1, dropY: 1 })).toBeNull()
})

test("moveWindowLua swaps with a window and restores the cursor", () => {
  const lua = L.moveWindowLua("0xab", { swapWith: "0xcd" })
  expect(lua).toContain('hl.dsp.window.swap({ window = "address:0xab", target = "address:0xcd" })')
  expect(lua).not.toContain("window.move")
  expect(lua).toContain("hl.dsp.cursor.move({ x = c.x, y = c.y })")
  expect(L.moveWindowLua("0xab", { swapWith: "x\" os.exit()" })).toBeNull()
  expect(L.moveWindowLua("0xab", { swapWith: "0xab" })).toBeNull()
})

test("fileUrl escapes file names and isImagePath skips videos", () => {
  expect(L.fileUrl("/home/me/walls/a #1?.png")).toBe("file:///home/me/walls/a%20%231%3F.png")
  expect(L.fileUrl("relative.png")).toBe("")
  expect(L.isImagePath("/w/a.WEBP")).toBe(true)
  expect(L.isImagePath("/w/a.mp4")).toBe(false)
})

test("parseGestureEvent accepts only well-formed events", () => {
  expect(L.parseGestureEvent("spaces:open:update:1.5:-2")).toEqual({ kind: "open", phase: "update", dx: 1.5, dy: -2 })
  expect(L.parseGestureEvent("spaces:move:end:1")).toEqual({ kind: "move", phase: "end", cancelled: true })
  expect(L.parseGestureEvent("spaces:open:start:nan:inf")).toEqual({ kind: "open", phase: "start", dx: 0, dy: 0 })
  expect(L.parseGestureEvent("spaces:zoom:start:1:1")).toBeNull()
  expect(L.parseGestureEvent("other:open:start:1:1")).toBeNull()
  expect(L.parseGestureEvent("spaces:open")).toBeNull()
})

test("open swipe progress runs from 0 to 0.99", () => {
  expect(L.openSwipeProgress(300, 300)).toBe(0)
  expect(L.openSwipeProgress(150, 300)).toBeCloseTo(0.5, 6)
  expect(L.openSwipeProgress(-50, 300)).toBeCloseTo(0.99, 6)
  expect(L.openSwipeProgress(900, 300)).toBe(0)
})

test("open swipe start needs a vertical swipe the right way", () => {
  expect(L.openSwipeStart(true, false, -3)).toBe("show")
  expect(L.openSwipeStart(true, false, 3)).toBe("")
  expect(L.openSwipeStart(true, true, 3)).toBe("hide")
  expect(L.openSwipeStart(true, true, -3)).toBe("")
  expect(L.openSwipeStart(false, false, -3)).toBe("")
})

test("lerpZoom runs from the zoomed workspace to the grid", () => {
  const fit = L.fitGrid(1920, 1080, 3, 3, 8)
  const closed = L.zoomShift(fit, 1920, 1080, 1, 1)
  expect(L.lerpZoom(fit, closed, 0)).toEqual({ scale: 1, x: closed.x, y: closed.y })
  const open = L.lerpZoom(fit, closed, 1)
  expect(open.scale).toBeCloseTo(fit.scale, 6)
  expect(open.x).toBeCloseTo(0, 6)
})

test("move swipe follows the fingers, clamps, and snaps to the nearest cell", () => {
  const fit = L.fitGrid(1920, 1080, 3, 3, 8)
  const start = L.zoomShift(fit, 1920, 1080, 0, 0)
  // Dragging right from the first cell can't go past it.
  expect(L.moveSwipeShift(fit, 1920, 1080, 3, 3, start, 100, 0, 300)).toEqual(start)
  // Dragging left by most of a monitor width lands nearest the second cell.
  const moved = L.moveSwipeShift(fit, 1920, 1080, 3, 3, start, -200, 0, 300)
  expect(moved.x).toBeCloseTo(start.x - 1280, 6)
  expect(L.nearestCell(fit, 1920, 1080, 3, 3, 10, moved)).toEqual({ x: 1, y: 0 })
  expect(L.nearestCell(fit, 1920, 1080, 3, 3, 10, start)).toEqual({ x: 0, y: 0 })
})

test("fitGrid keeps cells monitor-shaped and centred", () => {
  const fit = L.fitGrid(2560, 1080, 3, 3, 8)
  const box = L.cellBox(fit, 2560, 1080, 0, 0, fit.scale, 0, 0)
  expect(box.w / box.h).toBeCloseTo(2560 / 1080, 6)
  const last = L.cellBox(fit, 2560, 1080, 2, 2, fit.scale, 0, 0)
  // Equal margins on both sides of the shrunk axis.
  expect(box.x).toBeCloseTo(2560 - (last.x + last.w), 6)
  // The other axis is exactly gap-padded.
  expect(box.y).toBeCloseTo(8, 6)
  expect(last.y + last.h).toBeCloseTo(1080 - 8, 6)
})

test("fitGrid rejects impossible sizes", () => {
  expect(L.fitGrid(0, 1080, 3, 3, 8)).toBeNull()
  expect(L.fitGrid(100, 100, 3, 3, 40)).toBeNull()
  expect(L.fitGrid(100, 100, 0, 3, 8)).toBeNull()
})

test("zoomShift puts the cell over the whole monitor at scale 1", () => {
  const fit = L.fitGrid(1920, 1080, 3, 3, 8)
  const shift = L.zoomShift(fit, 1920, 1080, 2, 1)
  const box = L.cellBox(fit, 1920, 1080, 2, 1, 1, shift.x, shift.y)
  expect(box.x).toBeCloseTo(0, 6)
  expect(box.y).toBeCloseTo(0, 6)
  expect(box.w).toBe(1920)
})

test("workspace ids follow Omarchy's blocks of ten", () => {
  expect(L.workspaceId(0, 10, 3, 3, 0, 0)).toBe(1)
  expect(L.workspaceId(0, 10, 3, 3, 2, 2)).toBe(9)
  expect(L.workspaceId(1, 10, 3, 3, 0, 0)).toBe(11)
  expect(L.cellOf(15, 1, 10, 3, 3)).toEqual({ x: 1, y: 1 })
  expect(L.cellOf(10, 0, 10, 3, 3)).toBeNull()
  expect(L.cellOf(3, 1, 10, 3, 3)).toBeNull()
})

test("a 3x4 grid holds ten cells in rows of 4, 4 and a centred 2", () => {
  expect(L.gridCells(3, 4, 10)).toBe(10)
  expect(L.gridCells(3, 3, 10)).toBe(9)
  expect(L.lastRowOffset(3, 4, 10)).toBe(1)
  expect(L.lastRowOffset(2, 5, 10)).toBe(0)
  expect(L.cellOf(9, 0, 10, 3, 4)).toEqual({ x: 1, y: 2 })
  expect(L.cellOf(10, 0, 10, 3, 4)).toEqual({ x: 2, y: 2 })
  expect(L.cellOf(11, 0, 10, 3, 4)).toBeNull()
  expect(L.cellIndex(0, 2, 3, 4, 10)).toBe(-1)
  expect(L.cellIndex(3, 2, 3, 4, 10)).toBe(-1)
  expect(L.cellIndex(2, 2, 3, 4, 10)).toBe(9)
  // The empty spots never reach the next monitor's workspaces (11 and 12).
  expect(L.workspaceId(0, 10, 3, 4, 0, 2)).toBe(-1)
  expect(L.workspaceId(0, 10, 3, 4, 3, 2)).toBe(-1)
  expect(L.workspaceId(1, 10, 3, 4, 1, 2)).toBe(19)
  expect(L.gridSize("3x4")).toEqual({ rows: 3, cols: 4 })
})

test("stepCell skips the empty spots of a short last row", () => {
  // Down from 5 or 8 lands on the nearest of 9 and 10.
  expect(L.stepCell(0, 1, "down", 3, 4, 10, false)).toEqual({ x: 1, y: 2 })
  expect(L.stepCell(3, 1, "down", 3, 4, 10, false)).toEqual({ x: 2, y: 2 })
  // Right from 10 stops at the edge, or wraps to 9 when looping.
  expect(L.stepCell(2, 2, "right", 3, 4, 10, false)).toBeNull()
  expect(L.stepCell(2, 2, "right", 3, 4, 10, true)).toEqual({ x: 1, y: 2 })
  // Up from 1 wraps onto the last row's nearest cell.
  expect(L.stepCell(0, 0, "up", 3, 4, 10, true)).toEqual({ x: 1, y: 2 })
  expect(L.stepCell(1, 1, "right", 3, 3, 10, false)).toEqual({ x: 2, y: 1 })
})

test("nearestCell skips empty spots", () => {
  const fit = L.fitGrid(2560, 1080, 3, 4, 8)
  const corner = L.zoomShift(fit, 2560, 1080, 0, 2)
  // On a wide monitor the cell above the empty corner is nearer than the one beside it.
  expect(L.nearestCell(fit, 2560, 1080, 3, 4, 10, corner)).toEqual({ x: 0, y: 1 })
  expect(L.nearestCell(fit, 2560, 1080, 3, 4, 10, L.zoomShift(fit, 2560, 1080, 1, 2))).toEqual({ x: 1, y: 2 })
})

test("step stops at edges unless looping", () => {
  expect(L.step(0, 0, "left", 3, 3, false)).toBeNull()
  expect(L.step(0, 0, "left", 3, 3, true)).toEqual({ x: 2, y: 0 })
  expect(L.step(1, 1, "down", 3, 3, false)).toEqual({ x: 1, y: 2 })
  expect(L.step(1, 1, "sideways", 3, 3, false)).toBeNull()
})

test("highlight prefers hover, then keyboard, then fallback", () => {
  expect(L.visualWorkspace(4, 2, 1)).toBe(4)
  expect(L.visualWorkspace(-1, 2, 1)).toBe(2)
  expect(L.visualWorkspace(-1, -1, 1)).toBe(1)
})

test("stackOrder draws tiled first and recent focus on top", () => {
  const order = L.stackOrder([
    { id: "float-old", floating: true, focusHistoryID: 3 },
    { id: "tile-recent", floating: false, focusHistoryID: 0 },
    { id: "float-recent", floating: true, focusHistoryID: 1 },
    { id: "tile-old", floating: false, focusHistoryID: 2 },
  ]).map(w => w.id)
  expect(order).toEqual(["tile-old", "tile-recent", "float-old", "float-recent"])
})

test("parseBlocks reads connectors and skips FALLBACK", () => {
  expect(L.parseBlocks("0\tDP-8\tLenovo P40WD-40\n1\t\tFALLBACK\n2\tHDMI-A-1\tDell\n"))
    .toEqual({ "DP-8": 0, "HDMI-A-1": 2 })
  expect(L.parseBlocks("")).toEqual({})
})

test("animationsEnabled reads Hyprland's global switch", () => {
  expect(L.animationsEnabled('{"option": "animations:enabled", "bool": false, "set": true }')).toBe(false)
  expect(L.animationsEnabled('{"option": "animations:enabled", "bool": true, "set": true }')).toBe(true)
  expect(L.animationsEnabled("not json")).toBe(true)
})

test("animation timing follows Hyprland's config", () => {
  const anims = [[
    { name: "global", overridden: true, enabled: true, speed: 8, bezier: "default" },
    { name: "workspaces", overridden: true, enabled: false, speed: 1, bezier: "default" },
  ], [{ name: "default", X0: 0, Y0: 0.75, X1: 0.15, Y1: 1 }]]
  expect(L.animationMs(anims, "workspaces")).toBe(0)
  anims[0][1].enabled = true
  anims[0][1].speed = 4
  expect(L.animationMs(anims, "workspaces")).toBe(400)
  anims[0][1].overridden = false
  expect(L.animationMs(anims, "workspaces")).toBe(800)
  expect(L.bezierOf(anims, "workspaces")).toEqual([0, 0.75, 0.15, 1, 1, 1])
})

test("window moves inherit through windows to global", () => {
  const anims = [[
    { name: "global", overridden: true, enabled: true, speed: 8, bezier: "default" },
    { name: "windows", overridden: true, enabled: true, speed: 3.03, bezier: "easeOutQuint" },
    { name: "windowsMove", overridden: false, enabled: true, speed: 0, bezier: "" },
  ], [{ name: "easeOutQuint", X0: 0.23, Y0: 1, X1: 0.32, Y1: 1 }]]
  expect(L.animationMs(anims, "windowsMove")).toBe(303)
  expect(L.bezierOf(anims, "windowsMove")).toEqual([0.23, 1, 0.32, 1, 1, 1])
  anims[0][1].overridden = false
  expect(L.animationMs(anims, "windowsMove")).toBe(800)
})

test("hyprColor converts Hyprland ARGB", () => {
  expect(L.hyprColor("ff89b4fa 0deg", "#000")).toBe("#ff89b4fa")
  expect(L.hyprColor("0xaa595959", "#000")).toBe("#aa595959")
  expect(L.hyprColor("nope", "#000")).toBe("#000")
})
