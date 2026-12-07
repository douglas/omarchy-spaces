# Leopard Spaces

![Leopard Spaces: a grid overview of each monitor's workspaces](preview.png)

A grid overview of your workspaces for Omarchy. Press a key and each monitor
zooms out to a grid of its workspaces with every window drawn live, so you can
see everything at once, jump to a workspace, or drag a window to another one.

Leopard Spaces is my homage to Spaces from Mac OS X Leopard. I loved how one
key spread every desktop out in a grid, and how you could just grab a window
and drop it onto another one. Then Lion folded Spaces into Mission Control and
the grid went away. I missed it, so I rebuilt it for Omarchy.

Spaces is an Omarchy shell plugin written in QML. The shell loads it once and
keeps it running, and it works with what Omarchy already sets up: each
monitor's own workspaces, your wallpaper and bar in every cell, and your
Hyprland border colors and animations. It talks to Hyprland only through its
public IPC and Lua config, so a Hyprland update doesn't break it the way a
compiled Hyprland plugin can.

https://github.com/user-attachments/assets/c73b9132-df48-4b18-8bf8-9765535c1f0c

## Features

- A grid per monitor (3x3 by default) of that monitor's own workspaces.
  Omarchy gives every monitor its own workspaces 1-10, and each grid shows
  that monitor's.
- Live previews of every window, including windows on workspaces you can't
  see, drawn over your wallpaper with the bar in place.
- Borders in your Hyprland active and inactive border colors.
- **Mouse:** hover a workspace to highlight it and right-click to go there.
  Left-drag a window to move it: onto another workspace it lands beside the
  window under the cursor, on the side you drop it; onto a window in its own
  workspace the two swap places; a floating window lands where you drop it.
  Windows slide into place with Hyprland's own window animation.
- **Keyboard:** arrow keys or 1-9 (0 for a tenth cell) pick a workspace,
  Enter goes there, Escape closes the grid.
- **Touchpad (optional):** swipe up or down to open and close the grid under
  your fingers, and swipe with more fingers to slide between workspaces.
- Opens instantly, or zooms in and out with Hyprland's own `workspaces`
  animation when you have it turned on.
- **Grid sizes:** 2x2, 3x3, 2x5, or 4 + 4 + 2 (three rows, the last one
  centred), which suits wide monitors best. See [Grid size](#grid-size).
- **Bar widget (optional):** Omarchy's workspace numbers, one per grid cell
  (4, 9 or 10) instead of five.

## Install

```bash
omarchy plugin add https://github.com/douglas/omarchy-spaces.git --enable
```

Then bind a key to open it. In `~/.config/hypr/bindings.lua`:

```lua
o.bind("CTRL + UP", "Spaces", hl.dsp.global("spaces:toggle"))
```

`spaces:toggle` opens the grid on every monitor, or closes it.
`spaces:toggle-cursor` opens it on the focused monitor only.

### Bar widget (optional)

Omarchy's workspaces widget shows five numbers. Spaces ships a copy of it
that shows one per grid cell instead, and otherwise clicks, scrolls and
shows the layout glyph the same way. Put it next to Omarchy's:

```bash
omarchy bar put io.github.douglas.spaces --after omarchy.workspaces
```

Then delete the `omarchy.workspaces` entry from the bar layout in
`~/.config/omarchy/shell.json`, so the numbers show only once. Use one or
the other, not both: they share Omarchy's layout refresh command.

The copy is temporary. Omarchy's widget can't be told how many workspaces
to show yet, and an open pull request adds that setting:
[omacom/omarchy#15705](https://github.com/omacom/omarchy/pull/15705). Once
it ships in an Omarchy release, Spaces drops its copy and this section
becomes one command that sets Omarchy's own widget to the grid, for example:

```bash
omarchy bar set omarchy.workspaces persistent '[1,2,3,4,5,6,7,8,9]' --json
```

Until then, the copy only uses Omarchy's public shell modules, never its
internal ones, and follows Omarchy's widget in every other way.

## Grid size

Omarchy gives each monitor ten workspaces of its own, 1-10 (Hyprland numbers
them 1-10 on the first monitor, 11-20 on the next, and so on), so a grid shows
at most ten. Pick one of these sizes:

| Size | Command | Layout | Workspaces shown |
| --- | --- | --- | --- |
| 2x2 | `omarchy-shell spaces grid 2x2` | 2 rows of 2 | 1-4 |
| 3x3 (default) | `omarchy-shell spaces grid 3x3` | 3 rows of 3 | 1-9 |
| 2x5 | `omarchy-shell spaces grid 2x5` | 2 rows of 5 | 1-10 |
| 4 + 4 + 2 | `omarchy-shell spaces grid 3x4` | 3 rows of 4, 4 and 2, the last row centred | 1-10 |

4 + 4 + 2 suits wide monitors best: each cell keeps the monitor's shape, so
on a 21:9 screen its cells are about half again as big as 2x5's.

What the command does:

1. Saves the size as `rows` and `cols` in `~/.config/omarchy/spaces.json`,
   keeping your other settings.
2. If the new grid is smaller, moves every window on a workspace it would
   hide into its last workspace (3x3 to 2x2 moves windows on 5-9 into 4),
   and takes you there if your focused monitor was showing one of them. A
   bigger grid moves nothing.
3. Redraws right away: the next time you open the grid it has the new size,
   and a grid that is already open re-fits to it. The Spaces bar widget shows
   the matching workspace numbers.

It prints the new grid when it's done. If it can't change the grid, it
prints why instead: a size it doesn't know, or a `spaces.json` that isn't
valid JSON or can't be read (fix the file first, so Spaces doesn't
overwrite your edit).

You can also set `rows` and `cols` in `spaces.json` with a text editor.
Spaces picks up the change the same way (step 3), with two differences:

- It moves no windows. Windows on workspaces past the grid stay where they
  are; reach them with `Super + number`, and the bar widget still lists them.
- Any `rows` and `cols` from 1 to 10 work. The grid still shows at most ten
  workspaces: with more spots than that, its last row is short and centred
  (4 rows of 3 shows 3 + 3 + 3 + 1), and rows that would stay empty are
  dropped (5 rows of 3 becomes 4). A value outside 1-10 falls back to 3.

To see the grid your `spaces.json` gives, and whether Spaces had to change
any of it, run:

```bash
omarchy-shell spaces check
```

```
4 rows x 3 cols: 3 + 3 + 3 + 1, workspaces 1-10 on the first monitor
rows 5 -> 4: 3 cols hold all 10 workspaces in 4 rows
```

It also says when `spaces.json` isn't valid JSON or can't be read, in which
case Spaces uses the defaults.

## Touchpad gestures

Gestures are off by default, because Omarchy's default gestures use the same
fingers. To use them, turn off Omarchy's defaults in `~/.config/hypr/hyprland.lua`:

```lua
omarchy_default_gestures = false
```

and turn on Spaces' gestures in `~/.config/omarchy/spaces.json`:

```json
{
  "gestures": {
    "enabled": true,
    "openFingers": 3,
    "moveFingers": 4
  }
}
```

Spaces adds the gestures to Hyprland itself when it loads and after every
config reload. Changing the fingers takes effect right away. Hyprland keeps a
gesture until its config reloads, so after turning gestures off, run
`hyprctl reload`.

## Settings

All settings are optional and live in `~/.config/omarchy/spaces.json`.

| Setting | Default | What it does |
| --- | --- | --- |
| `rows`, `cols` | `3`, `3` | Grid size. A monitor has ten workspaces, so the grid holds at most ten: 3 rows of 4 holds 4 + 4 + 2, with the short last row centred. See [Grid size](#grid-size). |
| `loop` | `false` | Arrow keys wrap around at the edges of the grid. |
| `gestures.enabled` | `false` | Turn on the touchpad gestures. |
| `gestures.openFingers` | `3` | Fingers that open and close the grid (swipe up or down), 2 to 5. |
| `gestures.moveFingers` | `4` | Fingers that slide between workspaces while the grid is closed, 2 to 5. |
| `gestures.openDistance` | `300` | How far to swipe to open the grid fully. |
| `gestures.moveDistance` | `300` | How far to swipe to slide one workspace. |
| `gestures.openPositive` | `true` | `true`: swipe up opens. `false`: swipe down opens. |

## Commands

Spaces also answers on the shell's IPC, for scripts:

| Command | What it does |
| --- | --- |
| `omarchy-shell spaces toggle all` | Open on every monitor, or close. |
| `omarchy-shell spaces toggle cursor` | Open on the focused monitor, or close. |
| `omarchy-shell spaces open all` | Open (`cursor` for the focused monitor, anything else for all); does nothing if already open. |
| `omarchy-shell spaces close` | Close without switching workspace. |
| `omarchy-shell spaces select left` | Move the highlight (`left`, `right`, `up`, `down`, or a cell number from `1`). |
| `omarchy-shell spaces commit` | Go to the highlighted workspace. |
| `omarchy-shell spaces grid 2x2` | Set the grid size (`2x2`, `3x3`, `2x5`, or `3x4` for 4 + 4 + 2) and save it to `spaces.json`. A smaller grid moves windows it would hide into its last workspace. Prints the new grid, or why it wasn't changed. |
| `omarchy-shell spaces check` | Print the grid `spaces.json` gives, and any setting Spaces had to change. See [Grid size](#grid-size). |
| `omarchy-shell spaces isOpen` | Print `true` or `false`. |
| `omarchy-shell spaces debug` | Print Spaces' state as JSON, for bug reports. |

## What it changes in Hyprland

Spaces runs `hyprctl eval` to add two things, both gone after a config reload
until Spaces adds them again:

- A layer rule that turns off Hyprland's fade-in for the Spaces overlay, the
  same rule Omarchy uses for its own overlays.
- The touchpad gestures, only when you turn them on.

When you drop a window onto another workspace, Spaces briefly moves the
cursor to the drop point and sets dwindle's `force_split` to 0 (split follows
the cursor) for that one move, then puts both back. It never edits your
Hyprland config files. The only file it writes is `spaces.json`, when you pick
a grid size, and only if that file is valid JSON (or doesn't exist yet).

## Dependencies

- Omarchy 4, with its Quickshell shell, shell plugins and per-monitor
  workspaces.
- Hyprland 0.57 or newer, with the Lua config (`hl.*`).

## Remove

```bash
omarchy plugin remove io.github.douglas.spaces
```

Then delete the Spaces key binding and, if you made one, `~/.config/omarchy/spaces.json`.
If you used the gestures, run `hyprctl reload` so Hyprland lets go of those swipes.

## License

MIT. See [LICENSE](LICENSE).
