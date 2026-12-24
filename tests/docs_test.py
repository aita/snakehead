# SPDX-License-Identifier: MIT
"""The documentation hangs together.

Every page under docs/ is reached from docs/index.md through its `{toctree}` blocks, and every
relative link of docs/, README.md and COMPILER.md leads to a file that exists, its `#anchor` to
a heading of that file (the anchors GitHub makes). Needs no Sphinx.

    python tests/docs_test.py
"""

from __future__ import annotations

import os
import re
import sys
from functools import cache
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DOCS = ROOT / "docs"

FENCE = re.compile(r"^[ \t]*(`{3,}|~{3,})(.*)$")
TOCTREE = re.compile(r"^```\{toctree\}\n(.*?)^```$", re.M | re.S)
CODE_SPAN = re.compile(r"(`+)(?:(?!\n\n).)+?\1", re.S)
LINK = re.compile(r"\]\(([^()\s]+(?:\([^()\s]*\))?)\)")
HEADING = re.compile(r"^ {0,3}#{1,6}[ \t]+(.*?)(?:[ \t]+#+)?[ \t]*$")


def prose(text: str) -> str:
    """The text with its fenced blocks blanked, the lines kept."""
    out: list[str] = []
    fence = ""
    for line in text.split("\n"):
        m = FENCE.match(line)
        if not fence and m:
            fence = m[1]
        elif fence:
            if m and m[1].startswith(fence) and not m[2].strip():
                fence = ""
        else:
            out.append(line)
            continue
        out.append("")
    return "\n".join(out)


@cache
def anchors(path: Path) -> frozenset[str]:
    found: set[str] = set()
    seen: dict[str, int] = {}
    for line in prose(path.read_text(encoding="utf-8")).split("\n"):
        m = HEADING.match(line)
        if not m:
            continue
        title = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", m[1])
        slug = re.sub(r"[^\w\- ]", "", title.strip().lower()).replace(" ", "-")
        n = seen.get(slug, 0)
        seen[slug] = n + 1
        found.add(f"{slug}-{n}" if n else slug)
    return frozenset(found)


def entries(page: Path) -> list[Path]:
    """The pages a page's toctrees name."""
    out: list[Path] = []
    for block in TOCTREE.findall(page.read_text(encoding="utf-8")):
        lines = [line.strip() for line in block.split("\n")]
        glob = ":glob:" in lines
        for line in lines:
            if not line or line.startswith(":") or "://" in line:
                continue
            titled = re.fullmatch(r".*<(.+)>", line)
            name = titled[1] if titled else line
            if glob and "*" in name:
                out += [p for p in page.parent.glob(f"{name}.md") if p != page]
            else:
                out.append(page.parent / f"{name}.md")
    return out


def unreached() -> list[str]:
    bad: list[str] = []
    reached = {DOCS / "index.md"}
    todo = [DOCS / "index.md"]
    while todo:
        page = todo.pop()
        for p in entries(page):
            if not p.is_file():
                bad.append(f"{page.relative_to(ROOT)}: the toctree names {p.relative_to(ROOT)}, which is not there")
            elif p not in reached:
                reached.add(p)
                todo.append(p)
    missing = sorted(set(DOCS.rglob("*.md")) - reached)
    return bad + [f"{p.relative_to(ROOT)}: in no toctree that docs/index.md reaches" for p in missing]


def broken(page: Path) -> list[str]:
    bad: list[str] = []
    # a code span is blanked, its line breaks kept, so that a line's number stays
    text = CODE_SPAN.sub(lambda m: "`" + "\n" * m[0].count("\n") + "`", prose(page.read_text(encoding="utf-8")))
    for n, line in enumerate(text.split("\n"), 1):
        for target in LINK.findall(line):
            if re.match(r"[a-z][a-z0-9+.-]*:", target):
                continue
            path, _, anchor = target.partition("#")
            to = Path(os.path.normpath(page.parent / path)) if path else page
            where = f"{page.relative_to(ROOT)}:{n}: {target}"
            if not to.is_relative_to(ROOT) or not to.exists():
                bad.append(f"{where}: no such file")
            elif anchor and to.suffix == ".md" and anchor not in anchors(to):
                bad.append(f"{where}: no such heading")
    return bad


def main() -> int:
    pages = sorted(DOCS.rglob("*.md")) + [ROOT / "README.md", ROOT / "COMPILER.md"]
    bad = unreached() + [b for p in pages for b in broken(p)]
    for b in bad:
        print(f"FAIL {b}")
    print(f"{len(pages)} pages, {len(bad)} faults")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
