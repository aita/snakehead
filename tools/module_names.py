# SPDX-License-Identifier: MIT
"""Write compiler/ocaml/src/semantic/module_names.ml: the names that CPython's standard modules have, for
hasattr(module, "name"), which the compiler answers (semantic/front.ml).

    python tools/module_names.py           # rewrite the file
    python tools/module_names.py --check   # exit 1 when it is not what this writes

Run with CPython 3.14 on Linux: dir() of each module of stdlib/ and of those the compiler itself knows.
"""
from __future__ import annotations

import importlib
import re
import sys
import textwrap
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "compiler" / "ocaml" / "src" / "semantic" / "module_names.ml"
# what each module has as a module, and what depends on how it was imported (its submodules, sys's of one run)
LEFT_OUT = {"__cached__", "last_exc", "last_type", "last_value", "last_traceback", "ps1", "ps2", "tracebacklimit"}


def modules() -> list[str]:
    front = (ROOT / "compiler" / "ocaml" / "src" / "semantic" / "front.ml").read_text(encoding="utf-8")
    known = re.search(r"^let builtin_modules = \[(.*?)\]", front, re.M | re.S)
    assert known
    names = set(re.findall(r'"(\w+)"', known[1])) - {"snakehead"}
    for p in (ROOT / "stdlib").rglob("*.py"):
        parts = p.relative_to(ROOT / "stdlib").with_suffix("").parts
        if parts[0] not in ("nofiles",) and not parts[0].startswith("snakehead"):
            names.add(".".join(parts[:-1] if parts[-1] == "__init__" else parts))
    return sorted(n for n in names if not any(x.startswith("_") for x in n.split(".")))


def text() -> str:
    out = ["(* SPDX-License-Identifier: MIT *)", "(* The names of CPython 3.14's standard modules on Linux: written by tools/module_names.py; do not edit. *)", "", "let names = ["]
    for m in modules():
        # (a package's submodules are its names once something imports them)
        have = [n for n in dir(importlib.import_module(m)) if n not in LEFT_OUT and f"{m}.{n}" not in sys.modules]
        lines = textwrap.wrap(" ".join(have), 110, break_long_words=False)
        out.append(f'  ("{m}", "' + " \\\n    ".join(lines) + '");')
    return "\n".join([*out, "]", ""])


def main() -> int:
    if sys.version_info[:2] != (3, 14) or sys.platform != "linux":
        sys.exit("run it with CPython 3.14 on Linux")
    new = text()
    if "--check" in sys.argv[1:]:
        return 0 if OUT.read_text(encoding="utf-8") == new else 1
    OUT.write_text(new, encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main())
