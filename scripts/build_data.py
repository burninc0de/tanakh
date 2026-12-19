#!/usr/bin/env python3
"""Build the offline Tanakh database from the UXLC XML files in ~/Dev/torah.

The text is the Unicode/XML Leningrad Codex, UXLC 2.4 (27.5), Tanach.us Inc.,
West Redding, CT, USA, Oct 2025 (https://tanach.us). Its license allows the
biblical Hebrew text to be viewed or copied without restriction and asks that
Tanach.us be cited as the source.

Usage:
    python3 scripts/build_data.py [SOURCE_DIR]

SOURCE_DIR defaults to ~/Dev/torah/public/Books. The output is
data/tanakh.sqlite next to this script's parent folder.

Only the Hebrew text is kept. Display text preserves niqqud and cantillation
marks; a second, normalized column (letters only, final letters folded) backs
the full-text search.
"""
from __future__ import annotations

import os
import re
import sqlite3
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

# Canonical order and ids, matching the book list in ~/Dev/torah.
BOOKS = [
    ("GEN", "Genesis.xml"),
    ("EXO", "Exodus.xml"),
    ("LEV", "Leviticus.xml"),
    ("NUM", "Numbers.xml"),
    ("DEU", "Deuteronomy.xml"),
    ("JOS", "Joshua.xml"),
    ("JDG", "Judges.xml"),
    ("1SA", "Samuel_1.xml"),
    ("2SA", "Samuel_2.xml"),
    ("1KI", "Kings_1.xml"),
    ("2KI", "Kings_2.xml"),
    ("ISA", "Isaiah.xml"),
    ("JER", "Jeremiah.xml"),
    ("EZE", "Ezekiel.xml"),
    ("HOS", "Hosea.xml"),
    ("JOL", "Joel.xml"),
    ("AMO", "Amos.xml"),
    ("OBA", "Obadiah.xml"),
    ("JON", "Jonah.xml"),
    ("MIC", "Micah.xml"),
    ("NAM", "Nahum.xml"),
    ("HAB", "Habakkuk.xml"),
    ("ZEP", "Zephaniah.xml"),
    ("HAG", "Haggai.xml"),
    ("ZEC", "Zechariah.xml"),
    ("MAL", "Malachi.xml"),
    ("PSA", "Psalms.xml"),
    ("JOB", "Job.xml"),
    ("PRO", "Proverbs.xml"),
    ("ECC", "Ecclesiastes.xml"),
    ("SNG", "Song_of_Songs.xml"),
    ("RUT", "Ruth.xml"),
    ("LAM", "Lamentations.xml"),
    ("EST", "Esther.xml"),
    ("DAN", "Daniel.xml"),
    ("EZR", "Ezra.xml"),
    ("NEH", "Nehemiah.xml"),
    ("1CH", "Chronicles_1.xml"),
    ("2CH", "Chronicles_2.xml"),
]

# Cantillation marks, niqqud, meteg, rafe, shin/sin dots, qamats qatan.
MARKS_RE = re.compile(r"[\u0591-\u05bd\u05bf\u05c1\u05c2\u05c4\u05c5\u05c7]")
# Maqaf, sof pasuq, paseq, nun hafukha, geresh, gershayim, punctuation.
SEP_RE = re.compile(r"[^\u05d0-\u05ea]+")
FINAL_LETTERS = str.maketrans("ךםןףץ", "כמנפצ")


def plain(text: str) -> str:
    """Normalize Hebrew text for forgiving full-text search."""
    text = MARKS_RE.sub("", text)
    text = text.translate(FINAL_LETTERS)
    text = SEP_RE.sub(" ", text)
    return re.sub(r"\s+", " ", text).strip()


def verse_text(verse: ET.Element) -> str:
    """Join the words of a verse in source order.

    <q> is the qere (read) form and replaces the <k> ketiv beside it; the
    reader shows the read text cleanly, without bracketed variants.
    """
    text = ""
    for child in verse:
        if child.tag == "w":
            token = (child.text or "").strip()
        elif child.tag == "q":
            token = (child.text or "").strip()
        else:
            continue
        if not token:
            continue
        # A word ending in maqaf is joined to the next word without a space.
        if text and not text.endswith("\u05be"):
            text += " "
        text += token
    return text


def build(source: Path, target: Path) -> None:
    if target.exists():
        target.unlink()
    conn = sqlite3.connect(target)
    conn.executescript(
        """
        CREATE TABLE books (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            ordinal INTEGER NOT NULL,
            chapters INTEGER NOT NULL
        );
        CREATE TABLE verses (
            book TEXT NOT NULL,
            chapter INTEGER NOT NULL,
            verse INTEGER NOT NULL,
            text TEXT NOT NULL,
            plain TEXT NOT NULL
        );
        """
    )

    total_verses = 0
    for ordinal, (book_id, filename) in enumerate(BOOKS):
        root = ET.parse(source / filename).getroot()
        book = root.find(".//book")
        if book is None:
            raise SystemExit(f"{filename}: no <book> element")
        name_el = book.find("./names/hebrewname")
        name = (name_el.text or "").strip() if name_el is not None else book_id
        chapters = book.findall("c")
        rows = []
        for chapter in chapters:
            chapter_num = int(chapter.get("n", "0"))
            for verse in chapter.findall("v"):
                verse_num = int(verse.get("n", "0"))
                text = verse_text(verse)
                if not text:
                    continue
                rows.append((book_id, chapter_num, verse_num, text, plain(text)))
        conn.execute(
            "INSERT INTO books(id, name, ordinal, chapters) VALUES (?, ?, ?, ?)",
            (book_id, name, ordinal, len(chapters)),
        )
        conn.executemany(
            "INSERT INTO verses(book, chapter, verse, text, plain) VALUES (?, ?, ?, ?, ?)",
            rows,
        )
        total_verses += len(rows)
        print(f"{book_id:4s} {name:16s} {len(chapters):3d} chapters {len(rows):4d} verses")

    conn.execute("CREATE INDEX idx_verses_ref ON verses(book, chapter, verse)")
    conn.commit()
    conn.execute("VACUUM")
    conn.close()
    print(f"\n{len(BOOKS)} books, {total_verses} verses -> {target} ({target.stat().st_size / 1024:.0f} KiB)")


def main() -> None:
    source = Path(sys.argv[1]).expanduser() if len(sys.argv) > 1 else Path("~/Dev/torah/public/Books").expanduser()
    target = Path(__file__).resolve().parent.parent / "data" / "tanakh.sqlite"
    target.parent.mkdir(parents=True, exist_ok=True)
    build(source, target)


if __name__ == "__main__":
    main()
