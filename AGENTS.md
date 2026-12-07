# Agent notes

## Testing a change

- The manifest sets `keepLoaded: true`, so the shell never reloads Spaces:
  saving a file and `omarchy-shell shell reloadPlugins` both leave the old
  code running. Run `omarchy-restart-shell` after every edit before testing.
- `bun test` runs the Logic.js tests; every Logic.js function needs one.
- `omarchy plugin validate <repo path>` checks the manifest.
- No second monitor? `hyprctl output create headless SPACESTEST` adds a
  virtual one; drive the grid with `omarchy-shell spaces ...` and read its
  state with `omarchy-shell spaces debug`. Remove it with
  `hyprctl output remove SPACESTEST`.
