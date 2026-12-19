# Tanakh

![Tanakh reader panel](screenshot.png)

A Hebrew-only Tanakh reader for the Omarchy bar. It opens a keyboard panel
with the current chapter, a book picker, a chapter grid, and full-text search
across all 39 books.

The text is the Unicode/XML Leningrad Codex (UXLC 2.4), with niqqud and
cantillation marks preserved. No translations, commentary, or audio.

## Install

```bash
omarchy plugin add https://github.com/burninc0de/tanakh --enable
```

This clones the plugin into Omarchy's plugin folder, validates it, enables it
on the bar, and keeps it updatable with `omarchy plugin update tanakh`. Add
`--yes` when running non-interactively.

## Use

Click the bar icon (or run `omarchy-shell shell summon tanakh`) to open
the panel.

| Key | Action |
|-----|--------|
| `/` | Search the whole Tanakh |
| `B` | Book picker |
| `C` | Chapter grid |
| `←` / `→` | Next / previous chapter (in read view) |
| `↑` / `↓` | Scroll or move through lists/results |
| `Return` | Open selected book, chapter, or search result |
| `+` / `-` | Grow or shrink the verse text |
| `Esc` | Clear search, leave a picker, or close the panel |

Search ignores niqqud, cantillation, maqaf spacing, and final-letter forms, so
`על פני` finds `עַל־פְּנֵי` and `בראשית` finds `בְּרֵאשִׁית`. The current book
and chapter are saved between sessions. Font size is stored per widget (12–30,
default 17) and can also be set with `omarchy bar set tanakh fontSize 20`.

## Files

- `Panel.qml` — bar label, keyboard panel, reader, pickers and search UI.
- `scripts/tanakh_ctl.py` — JSON interface to the SQLite database
  (`init`, `chapter <book> <chapter>`, `search <query>`).
- `scripts/build_data.py` — rebuilds `data/tanakh.sqlite` from the UXLC XML
  source files.
- `data/tanakh.sqlite` — generated offline database (39 books, 23,213 verses).
- `screenshot.png` — the panel shown above.

To rebuild the database from the plugin folder:

```bash
python3 scripts/build_data.py
```

## License

MIT © André Klein
