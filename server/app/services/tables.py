"""GFM pipe tables: parse, write and find them in page content.

Same rules as the apps' `MarkdownTable` (macOS `NotesSyncCore/Table.swift`, Android
`markdown/MarkdownTable.kt`), so a table written here looks the same as one edited in a grid:
one space inside each pipe, columns padded to the widest cell (counted in code points), a `|`
inside a cell written as `\\|`, a delimiter row of dashes with `:` for alignment.
"""

from __future__ import annotations

import re
from dataclasses import dataclass, field

ALIGNS = ("none", "left", "center", "right")

_FENCE_RE = re.compile(r"^(```+|~~~+)")

# `<!-- widths: 120 - 340 -->` right under a table: column widths in points, `-` = automatic (CONTRACT §3).
WIDTHS_RE = re.compile(r"^<!-- widths:((?: (?:\d{1,5}|-))+) *-->\s*$")
WIDTH_MIN, WIDTH_MAX = 40, 2000


@dataclass
class Table:
    header: list[str]
    align: list[str] = field(default_factory=list)
    rows: list[list[str]] = field(default_factory=list)
    widths: list[int | None] = field(default_factory=list)

    def __post_init__(self) -> None:
        n = max(1, len(self.header), *(len(r) for r in self.rows))
        self.header = _pad([_clean(c) for c in self.header], n, "")
        self.align = _pad([a if a in ALIGNS else "none" for a in self.align], n, "none")
        self.rows = [_pad([_clean(c) for c in r], n, "") for r in self.rows]
        self.widths = _pad([None if w is None else min(max(int(w), WIDTH_MIN), WIDTH_MAX) for w in self.widths], n, None)[:n]

    @property
    def column_count(self) -> int:
        return len(self.header)

    def serialize(self) -> str:
        n = self.column_count
        head = [_esc(c) for c in self.header]
        body = [[_esc(c) for c in r] for r in self.rows]
        width = [max(3, len(head[c]), *(len(r[c]) for r in body)) for c in range(n)]

        def line(cells: list[str]) -> str:
            return "| " + " | ".join(cells[c] + " " * (width[c] - len(cells[c])) for c in range(n)) + " |"

        def delim(c: int) -> str:
            w, a = width[c], self.align[c]
            if a == "left":
                return ":" + "-" * (w - 1)
            if a == "right":
                return "-" * (w - 1) + ":"
            if a == "center":
                return ":" + "-" * (w - 2) + ":"
            return "-" * w

        out = [line(head), "| " + " | ".join(delim(c) for c in range(n)) + " |", *(line(r) for r in body)]
        if any(w is not None for w in self.widths):
            out.append("<!-- widths: " + " ".join("-" if w is None else str(w) for w in self.widths) + " -->")
        return "\n".join(out)


def parse_widths(line: str) -> list[int | None] | None:
    """The column widths in a widths line, or None for any other line."""
    m = WIDTHS_RE.match(line)
    return [None if p == "-" else int(p) for p in m.group(1).split()] if m else None


def _clean(value: object) -> str:
    return str(value if value is not None else "").replace("\r", "").replace("\n", " ").strip()


def _esc(cell: str) -> str:
    return cell.replace("|", "\\|")


def _pad(items: list, n: int, fill):  # type: ignore[no-untyped-def]
    return items + [fill] * (n - len(items)) if len(items) < n else items


def split_row(line: str) -> list[str]:
    """`| a | b \\| c |` -> `["a", "b | c"]`; pipes inside backtick code spans don't split."""
    s = line.strip()
    if s.startswith("|"):
        s = s[1:]
    if s.endswith("|") and not s.endswith("\\|"):
        s = s[:-1]
    cells: list[str] = []
    cur: list[str] = []
    in_code = 0
    i = 0
    while i < len(s):
        ch = s[i]
        if ch == "\\" and i + 1 < len(s) and s[i + 1] == "|":
            cur.append("|")
            i += 2
            continue
        if ch == "`":
            run = 0
            while i < len(s) and s[i] == "`":
                run += 1
                i += 1
            cur.append("`" * run)
            if in_code == 0:
                in_code = run
            elif in_code == run:
                in_code = 0
            continue
        if ch == "|" and in_code == 0:
            cells.append("".join(cur).strip())
            cur = []
        else:
            cur.append(ch)
        i += 1
    cells.append("".join(cur).strip())
    return cells


def _delimiter(line: str) -> list[str] | None:
    out: list[str] = []
    for c in split_row(line):
        s = c.strip()
        dashes = s.strip(":")
        if not dashes or set(dashes) != {"-"}:
            return None
        left, right = s.startswith(":"), s.endswith(":")
        out.append("center" if left and right else "left" if left else "right" if right else "none")
    return out or None


def parse(text: str) -> Table | None:
    """None when the text isn't a GFM table (no delimiter row under the header)."""
    lines = [ln.strip() for ln in text.split("\n") if ln.strip()]
    if len(lines) < 2:
        return None
    aligns = _delimiter(lines[1])
    if aligns is None:
        return None
    header = split_row(lines[0])
    if not header:
        return None
    body = lines[2:]
    widths = parse_widths(body[-1]) if body else None
    if widths is not None:
        body = body[:-1]
    return Table(header=header, align=aligns, rows=[split_row(ln) for ln in body], widths=widths or [])


@dataclass
class Found:
    start: int  # first line index
    end: int  # one past the last line
    table: Table


def find_tables(content: str) -> list[Found]:
    """Every pipe table in the page, in order, skipping fenced code. A table is a run of lines
    starting with `|` (the apps' parsers use the same rule) whose second line is a delimiter row."""
    lines = content.split("\n")
    found: list[Found] = []
    fence: str | None = None
    i = 0
    while i < len(lines):
        ln = lines[i]
        m = _FENCE_RE.match(ln)
        if fence is not None:
            if m and m.group(1)[0] == fence[0] and len(m.group(1)) >= len(fence) and not ln[len(m.group(1)) :].strip():
                fence = None
            i += 1
            continue
        if m:
            fence = m.group(1)
            i += 1
            continue
        if ln.startswith("|"):
            j = i
            while j < len(lines) and lines[j].startswith("|"):
                j += 1
            if j < len(lines) and WIDTHS_RE.match(lines[j]):
                j += 1
            t = parse("\n".join(lines[i:j]))
            if t is not None:
                found.append(Found(i, j, t))
            i = j
            continue
        i += 1
    return found


def replace_table(content: str, found: Found, table: Table) -> str:
    lines = content.split("\n")
    return "\n".join(lines[: found.start] + table.serialize().split("\n") + lines[found.end :])
