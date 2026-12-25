# SPDX-License-Identifier: MIT
"""Sphinx's configuration. The pages are the Markdown files of this directory, read by MyST.

    pip install -r docs/requirements.txt
    sphinx-build -W --keep-going docs build/docs
"""

from __future__ import annotations

import os
import re
from pathlib import Path

DOCS = Path(__file__).resolve().parent
ROOT = DOCS.parent
REPOSITORY = "https://github.com/aita/snakehead"

project = "Snakehead"
author = "The Snakehead authors"
version = release = re.search(
    r'^let version = "([^"]+)"', (ROOT / "compiler" / "ocaml" / "src" / "cli" / "main.ml").read_text(encoding="utf-8"), re.M
)[1]

extensions = ["myst_parser"]
source_suffix = {".md": "markdown"}
exclude_patterns = ["requirements.txt"]

# `file.md#section` links, with the anchors GitHub makes
myst_heading_anchors = 6

highlight_language = "text"  # a fence without a language is plain text

html_theme = "furo"
html_title = "Snakehead"

# `[...]` lexing of some blocks fails (a fragment, or a language's extension Pygments lacks); the
# block is then shown without colours
suppress_warnings = ["misc.highlighting_failure"]

# a fence, or a code span, or the target of a link that goes up a directory
_PARTS = re.compile(
    r"(?P<code>^[ \t]*(?P<fence>```|~~~).*?^[ \t]*(?P=fence)[ \t]*$|(?P<tick>`+)(?:(?!\n\n).)+?(?P=tick))"
    r"|\]\((?P<target>\.\./[^)\s#]*)(?P<anchor>#[^)\s]*)?\)",
    re.M | re.S,
)


def _links_out_of_docs(app, docname, source) -> None:
    """A link to a file outside docs/ works on GitHub as written; here it points there."""
    here = (DOCS / docname).parent

    def replace(m: re.Match[str]) -> str:
        if m["code"] is not None:
            return m[0]
        path = Path(os.path.normpath(here / m["target"]))
        if path.is_relative_to(DOCS) or not path.is_relative_to(ROOT) or not path.exists():
            return m[0]  # left for Sphinx, which warns of a missing one
        kind = "tree" if path.is_dir() else "blob"
        return f"]({REPOSITORY}/{kind}/main/{path.relative_to(ROOT).as_posix()}{m['anchor'] or ''})"

    source[0] = _PARTS.sub(replace, source[0])


def _release_titles(app, docname, source) -> None:
    """A release's notes are its tag's message, with no heading: give the page one."""
    if docname.startswith("releases/"):
        source[0] = f"# Snakehead {docname.removeprefix('releases/')}\n\n{source[0]}"


def setup(app):
    app.connect("source-read", _links_out_of_docs)
    app.connect("source-read", _release_titles)
    return {"parallel_read_safe": True, "parallel_write_safe": True}
