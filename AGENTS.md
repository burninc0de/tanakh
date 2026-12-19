# AGENTS.md

Omarchy bar widget plugin (Quickshell/QML) for reading and searching the Hebrew
Tanakh offline. The plugin entry point is `Panel.qml`, declared in `manifest.json`
(`kinds: ["bar-widget"]`, `entryPoints.barWidget`). `README.md` is for users —
keep it current and free of local machine paths.

## No build / test / lint toolchain

There is no `package.json`, CI, or test suite. QML is interpreted at runtime by
`omarchy-shell`. Manual verification:

- `omarchy plugin validate .` — checks `manifest.json` and the plugin folder.
- `python3 scripts/tanakh_ctl.py init` — lists books and the saved position.
- `python3 scripts/tanakh_ctl.py chapter GEN 1` — returns a chapter as JSON.
- `python3 scripts/tanakh_ctl.py search "בראשית ברא"` — exercises full-text search.
- `omarchy-shell shell summon tanakh` then `omarchy-shell shell hide tanakh` —
  opens and dismisses the panel against the running shell.
- `journalctl --user -n 50 --no-pager | grep omarchy-shell` — QML warnings/errors.

Saving a file under the plugin folder triggers a plugin reload, but a panel or
bar widget that is already loaded can keep its old QML. When an edit does not
show up, run `omarchy-shell shell reloadPlugins` and, if it still persists,
`omarchy-restart-shell`.

## Host-provided API (not in this repo)

`Panel.qml` extends the shell's `Panel` base and imports `qs.Commons`,
`qs.Commons as Commons`, and `qs.Ui`. Components such as `KeyboardPanel`,
`WidgetButton`, `Button`, `TextField`, `CursorSurface`, and `ScrollBar` come
from the shell at `/usr/share/omarchy/shell/`. The `Panel` base injects
`root.bar`, `root.settings`, `root.opened`, and `open()` / `close()` / `toggle()`
/ `switchPanel(direction)` / `setting(name, fallback)`. Do not vendor or edit
those components; changes there belong upstream.

## Files

- `Panel.qml` — bar button, keyboard panel, reader, book picker, chapter grid,
  search results, and font-size controls.
- `scripts/tanakh_ctl.py` — Python/SQLite data bridge used by `Panel.qml`.
- `scripts/build_data.py` — regenerates `data/tanakh.sqlite` from the UXLC XML
  source files (accepts the source directory as an argument).
- `data/tanakh.sqlite` — committed offline database (39 books, 23,213 verses).
- `manifest.json` — plugin manifest, including the `fontSize` setting schema.
- `README.md`, `screenshot.png`, `LICENSE`, `NOTICE.md`.

## Data contract

`Panel.qml` never reads the SQLite file directly. It launches
`python3 scripts/tanakh_ctl.py <command>` and parses the last line of stdout as
one JSON object. Every command returns `{"ok": true, ...}` or
`{"ok": false, "error": "..."}`:

- `init` → `{ok, books: [{id, name, chapters}], last: {book, chapter}}`
- `chapter <book> <chapter>` → `{ok, book, name, chapter, chapters, verses: [[n, text], ...]}`
  and saves the position to the Omarchy state directory.
- `search <query>` → `{ok, query, total, more, results: [[book, name, chapter, verse, text], ...]}`

Search normalizes both the stored text and the query by stripping niqqud and
cantillation, folding final letters, and turning maqaf/punctuation into spaces.
If you change normalization, change it in both `build_data.py` and
`tanakh_ctl.py` (and rebuild the database) or search and storage will disagree.

The text is the Unicode/XML Leningrad Codex (UXLC 2.4, Tanach.us Inc.); keep
the attribution in `README.md`, `NOTICE.md`, and the `build_data.py` docstring
when touching data or licensing. The plugin's MIT license covers its code, not
ownership of the biblical text.

## Wiring rules

- `moduleName` and `ipcTarget` in `Panel.qml` must equal the manifest id
  (`tanakh`). The `Panel` base owns the IPC handler.
- Reserve a scrollbar gutter on the Flickable (`scrollGutter` / `panelScroll`)
  so the bar never covers verse text or numbers.
- Keep `data/tanakh.sqlite` in sync with the extraction code: after editing
  `scripts/build_data.py`, rebuild with `python3 scripts/build_data.py` and
  commit the database.
- Font size is a real bar-widget setting: declare it in `manifest.json`
  (`barWidget.defaults` and `barWidget.schema`) and read it through
  `root.setting("fontSize", 17)`. Persist changes with `persistSettings()`,
  which updates `root.settings` and calls `bar.shell.updateEntryInline`.
- Do not add polling timers or background processes. The only `Timer` is the
  short search debounce, started from input; all `Process` objects run on demand
  and stay inert while the panel is closed.
- The panel is always RTL regardless of the Omarchy UI language. Keys are
  handled directly on `keyCatcher` rather than through `PanelKeyCatcher`, so
  `Left`/`Right` move forward/backward in Hebrew reading order in any locale.
  When `searchField` has focus, key handling must leave text input alone.
- Keep display `Text` elements on `textFormat: Text.PlainText`; all visible
  content comes from the local database, but plain text avoids markup surprises.
- Regenerate `screenshot.png` when the panel layout changes, and keep the
  install command prominent at the top of `README.md`.
