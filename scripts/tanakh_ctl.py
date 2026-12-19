#!/usr/bin/env python3
"""Query the offline Tanakh database for the tanakh Omarchy plugin.

Every invocation prints one JSON object on stdout. Errors are reported as
{"ok": false, "error": "..."} and exit 0 so the QML side can show them.
"""
from __future__ import annotations

import json
import os
import re
import sqlite3
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DB_PATH = ROOT / "data" / "tanakh.sqlite"

SEARCH_LIMIT = 100
QUERY_MAX = 120

MARKS_RE = re.compile(r"[\u0591-\u05bd\u05bf\u05c1\u05c2\u05c4\u05c5\u05c7]")
SEP_RE = re.compile(r"[^\u05d0-\u05ea]+")
FINAL_LETTERS = str.maketrans("ךםןףץ", "כמנפצ")


def state_path() -> Path:
    state_home = os.environ.get("XDG_STATE_HOME") or str(Path("~/.local/state").expanduser())
    return Path(state_home) / "omarchy" / "tanakh.json"


def normalize(query: str) -> str:
    text = MARKS_RE.sub("", query)
    text = text.translate(FINAL_LETTERS)
    text = SEP_RE.sub(" ", text)
    return re.sub(r"\s+", " ", text).strip()


def connect() -> sqlite3.Connection:
    conn = sqlite3.connect(f"file:{DB_PATH}?mode=ro", uri=True)
    conn.row_factory = sqlite3.Row
    return conn


def emit(payload: dict) -> None:
    print(json.dumps(payload, ensure_ascii=False))


def fail(message: str) -> None:
    emit({"ok": False, "error": message})


def book_meta(conn: sqlite3.Connection, book_id: str):
    return conn.execute(
        "SELECT id, name, chapters FROM books WHERE id = ?", (book_id,)
    ).fetchone()


def read_state(conn: sqlite3.Connection) -> dict:
    fallback = {"book": "GEN", "chapter": 1}
    try:
        data = json.loads(state_path().read_text(encoding="utf-8"))
        if not isinstance(data, dict):
            return fallback
        book = str(data.get("book", "GEN"))
        chapter = int(data.get("chapter", 1))
        meta = book_meta(conn, book)
        if meta is None or chapter < 1 or chapter > meta["chapters"]:
            return fallback
        return {"book": book, "chapter": chapter}
    except (OSError, ValueError):
        return fallback


def write_state(book: str, chapter: int) -> None:
    try:
        path = state_path()
        path.parent.mkdir(parents=True, exist_ok=True)
        payload = json.dumps({"book": book, "chapter": chapter}, ensure_ascii=False)
        fd, tmp = tempfile.mkstemp(dir=str(path.parent), prefix=".tanakh-", suffix=".json")
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            handle.write(payload)
        os.replace(tmp, path)
    except OSError:
        pass


def cmd_init(conn: sqlite3.Connection) -> None:
    books = [
        {
            "id": row["id"],
            "name": row["name"],
            "chapters": row["chapters"],
        }
        for row in conn.execute("SELECT id, name, chapters FROM books ORDER BY ordinal")
    ]
    emit({"ok": True, "books": books, "last": read_state(conn)})


def cmd_chapter(conn: sqlite3.Connection, book_id: str, raw_chapter: str) -> None:
    meta = book_meta(conn, book_id)
    if meta is None:
        fail("unknown book")
        return
    try:
        chapter = int(raw_chapter)
    except ValueError:
        fail("bad chapter")
        return
    chapter = max(1, min(meta["chapters"], chapter))
    verses = [
        [row["verse"], row["text"]]
        for row in conn.execute(
            "SELECT verse, text FROM verses WHERE book = ? AND chapter = ? ORDER BY verse",
            (book_id, chapter),
        )
    ]
    write_state(book_id, chapter)
    emit(
        {
            "ok": True,
            "book": book_id,
            "name": meta["name"],
            "chapter": chapter,
            "chapters": meta["chapters"],
            "verses": verses,
        }
    )


def cmd_search(conn: sqlite3.Connection, query: str) -> None:
    needle = normalize(query[:QUERY_MAX])
    if not needle:
        emit({"ok": True, "query": "", "total": 0, "more": False, "results": []})
        return
    escaped = needle.replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_")
    pattern = f"%{escaped}%"
    rows = conn.execute(
        """
        SELECT v.book, b.name, v.chapter, v.verse, v.text
        FROM verses v JOIN books b ON b.id = v.book
        WHERE v.plain LIKE ? ESCAPE '\\'
        ORDER BY b.ordinal, v.chapter, v.verse
        """,
        (pattern,),
    ).fetchall()
    total = len(rows)
    results = [
        [row["book"], row["name"], row["chapter"], row["verse"], row["text"]]
        for row in rows[:SEARCH_LIMIT]
    ]
    emit(
        {
            "ok": True,
            "query": needle,
            "total": total,
            "more": total > SEARCH_LIMIT,
            "results": results,
        }
    )


def main() -> None:
    if not DB_PATH.exists():
        fail("database missing; run scripts/build_data.py")
        return
    if len(sys.argv) < 2:
        fail("usage: tanakh_ctl.py <init|chapter|search> ...")
        return
    command = sys.argv[1]
    conn = connect()
    try:
        if command == "init":
            cmd_init(conn)
        elif command == "chapter" and len(sys.argv) >= 4:
            cmd_chapter(conn, sys.argv[2], sys.argv[3])
        elif command == "search" and len(sys.argv) >= 3:
            cmd_search(conn, " ".join(sys.argv[2:]))
        else:
            fail("unknown command")
    except sqlite3.Error as exc:
        fail(f"database error: {exc}")
    finally:
        conn.close()


if __name__ == "__main__":
    main()
