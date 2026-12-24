# SPDX-License-Identifier: MIT
"""Writes tests/re/calls.jsonl: the calls CPython's own test_re.py makes with a replacement, a count,
a pos or an endpos, taken by running it with functions of re that note their arguments.

    python tests/re/record.py CPYTHON/Lib

A line is [KIND, FLAGS, PATTERN, TEXT, REPL, COUNT, POS, ENDPOS], as tests/re/module.py takes them
(texts in latin-1 of a bytes pattern). What needs an object the typed module has no place for (a
memoryview, a subclass of str, a str pattern with a bytes text) is left out, and so are the texts
of more than 1500 characters.
"""
from __future__ import annotations

import io
import json
import re
import sys
import unittest
import warnings
from pathlib import Path
from typing import Any

FAR = 1 << 40
seen: dict[tuple[Any, ...], None] = {}


def note(p: Any, text: Any, flags: Any = 0, repl: Any = None, count: Any = 0, pos: Any = 0, endpos: Any = FAR) -> None:
    if isinstance(p, Proxy):
        p = p.real
    if isinstance(p, re.Pattern):
        flags = p.flags & ~(32 if isinstance(p.pattern, str) and not p.flags & 256 else 0)
        p = p.pattern
    if type(p) not in (str, bytes) or type(text) is not type(p) or len(p) > 600 or len(text) > 1500:
        return
    if type(repl) is not type(p):
        if repl is None and count == 0 and pos == 0 and endpos == FAR:
            return   # (in texts.jsonl)
        repl = "-" if isinstance(p, str) else b"-"

    def plain(x: Any) -> str:
        return x if isinstance(x, str) else x.decode("latin-1")
    seen.setdefault(("s" if isinstance(p, str) else "b", int(flags) & ~128, plain(p), plain(text), plain(repl),
                     int(count), max(-FAR, min(int(pos), FAR)), max(-FAR, min(int(endpos), FAR))))


class Proxy:
    """A Pattern that notes the calls of its methods."""

    def __init__(self, real: Any) -> None:
        self.real = real

    def __getattr__(self, name: str) -> Any:
        value = getattr(self.real, name)
        if name not in ("match", "fullmatch", "search", "findall", "finditer", "split", "sub", "subn"):
            return value

        def call(*a: Any, **k: Any) -> Any:
            try:
                if name in ("sub", "subn"):
                    note(self.real, k.get("string", a[1] if len(a) > 1 else None), 0, k.get("repl", a[0] if a else None),
                         k.get("count", a[2] if len(a) > 2 else 0))
                elif name == "split":
                    note(self.real, k.get("string", a[0] if a else None), 0, None, k.get("maxsplit", a[1] if len(a) > 1 else 0))
                else:
                    note(self.real, k.get("string", a[0] if a else None), 0, None, 0, k.get("pos", a[1] if len(a) > 1 else 0),
                         k.get("endpos", a[2] if len(a) > 2 else FAR))
            except (TypeError, ValueError):
                pass
            return value(*a, **k)
        return call

    def __eq__(self, other: object) -> bool:
        return bool(self.real == (other.real if isinstance(other, Proxy) else other))

    def __hash__(self) -> int:
        return hash(self.real)

    def __repr__(self) -> str:
        return repr(self.real)


def main() -> int:
    sys.path.append(sys.argv[1])
    warnings.simplefilter("ignore")
    made = re.compile
    subs = {n: getattr(re, n) for n in ("sub", "subn", "split")}

    def compiled(pattern: Any, flags: Any = 0) -> Any:
        return Proxy(made(pattern.real if isinstance(pattern, Proxy) else pattern, flags))

    def noting(name: str) -> Any:
        def call(pattern: Any, *a: Any, **k: Any) -> Any:
            try:
                if name == "split":
                    note(pattern, a[0], k.get("flags", a[2] if len(a) > 2 else 0), None, k.get("maxsplit", a[1] if len(a) > 1 else 0))
                else:
                    note(pattern, a[1], k.get("flags", a[3] if len(a) > 3 else 0), a[0], k.get("count", a[2] if len(a) > 2 else 0))
            except (TypeError, ValueError, IndexError):
                pass
            return subs[name](pattern.real if isinstance(pattern, Proxy) else pattern, *a, **k)
        return call
    from test import test_re  # type: ignore[import-not-found]
    re.compile = compiled
    for n in subs:
        setattr(re, n, noting(n))
    unittest.TextTestRunner(stream=io.StringIO(), verbosity=0).run(unittest.defaultTestLoader.loadTestsFromModule(test_re))
    lines = [json.dumps(list(c)) for c in seen]
    (Path(__file__).parent / "calls.jsonl").write_text("\n".join(lines) + "\n", encoding="ascii")
    print(len(lines), "calls")
    return 0


if __name__ == "__main__":
    sys.exit(main())
