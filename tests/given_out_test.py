#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""APP.exports (compiler/ocaml/src/driver/given_out.ml): what a program gives the modules that it loads, and `build --lib --vm --against` it.

    python tests/given_out_test.py [--snakehead EXE]

- `snakehead build --vm` of a program with modules in [exports] writes the file: the public names of the registered modules, with what they take.
- Each wrong module of WRONG is an error at the place where it asks for what the program does not give; without --against it compiles.
- The plug-ins of tests/loading that go with a program are without an error against it, and RIGHT is; their images are the same with
  the file and without.
- A file that is no such file, or of another version, is refused.
"""
from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SNAKEHEAD = ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"
LOADING = ROOT / "tests" / "loading"

API = '''\
"""What the program gives."""
from dataclasses import dataclass

import deep

LIMIT = 3
_hidden = 1


class App:
    def __init__(self, name: str, size: int = 1) -> None:
        self.name = name
        self.size = size


@dataclass
class Point:
    x: int
    y: float = 0.0


def add(a: int, b: int = 2, *, scale: float = 1.0) -> float:
    return (a + b) * scale


def first[T](xs: list[T]) -> T:
    return xs[0]


def many(*xs: int, k: str = "") -> int:
    return len(xs) + len(k)


def _private() -> None:
    pass
'''
APP = '''\
import importlib
import sys

import api
import deep

sys.path.insert(0, "plugins")
if len(sys.argv) > 1:
    importlib.import_module(sys.argv[1]).register(api.App("a"))
print(api.add(1), api.first([1]), api.many(1, k="a"), api.Point(1), deep.down("x"), api.LIMIT)
'''
DEEP = "def down(s: str) -> str:\n    return s\n"

RIGHT = '''\
import api
from api import add, App as Program, many
import deep as d


def register(app):
    print(add(1), add(1, 2), add(1, b=2, scale=2), add(*[1, 2]), add(**{"a": 1}), add(True))
    print(api.Point(1, 2), api.Point(x=1), Program("x", size=2), many(1, 2, 3, k="v"), api.first([1]))
    print(d.down("a"), api.LIMIT, api.__name__)
    api.LIMIT = 4


def shadowed(add, api):
    return add("x", "y", "z") + api.nothing


class C:
    many = 3
    x = [add for add in (1, 2)]
'''
# (the module, the line, what the error says)
WRONG = [
    ("import api\n\n\ndef register(app):\n    api.nothing()\n", 5, "the program gives no nothing in api"),
    ("from api import App, nothing\n", 1, "the program gives no nothing in api"),
    ("import api\nprint(api._hidden)\n", 2, "the program gives no _hidden in api"),
    ("import api\nprint(api.add())\n", 2, "needs an argument for a"),
    ("import api\nprint(api.add(1, 2, 3))\n", 2, "takes 2 positional arguments and this call gives 3"),
    ("import api\nprint(api.add(1, c=3))\n", 2, "has no parameter c"),
    ("import api\nprint(api.add(1, a=3))\n", 2, "a is given twice"),
    ('from api import add as plus\nprint(plus("1"))\n', 2, "takes int for a in the program, not str"),
    ("import api\nprint(api.add(1, scale=None))\n", 2, "takes float for scale in the program, not None"),
    ("import api as a\nclass C:\n    def f(self):\n        return lambda: a.App()\n", 4, "needs an argument for name"),
    ("import api\nprint(api.Point(1, 2.0, 3))\n", 2, "takes 2 positional arguments"),
    ("import deep\nprint(deep.down(1))\n", 2, "takes str for s in the program, not int"),
]


def main() -> int:
    ap = argparse.ArgumentParser(description=(__doc__ or "").split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=SNAKEHEAD)
    exe = str(ap.parse_args().snakehead.resolve())
    failed: list[str] = []

    def run(*words: str, cwd: Path) -> tuple[int, str]:
        r = subprocess.run([exe, *words], cwd=cwd, capture_output=True, text=True, encoding="utf-8", env=os.environ | {"SNAKEHEAD_STDLIB": str(ROOT / "stdlib")})
        return r.returncode, r.stdout + r.stderr

    def image(d: Path, plugin: str, *against: str) -> bytes | str:
        out = d / "made.shbc"
        out.unlink(missing_ok=True)
        code, said = run("build", "--lib", "--vm", plugin, "-o", str(out), *against, cwd=d)
        return out.read_bytes() if code == 0 else said

    with tempfile.TemporaryDirectory() as tmp:
        d = Path(tmp)
        for name, text in (("api.py", API), ("app.py", APP), ("deep.py", DEEP), ("snakehead.toml", '[exports]\nmodules = ["api", "deep"]\n')):
            (d / name).write_text(text)
        code, said = run("build", "--vm", "app.py", "-o", "app.shbc", cwd=d)
        if code != 0:
            print("FAIL the program:", said)
            return 1
        given = json.loads((d / "app.exports").read_text())
        names = {m["name"]: {n["name"] for n in m["names"]} for m in given["modules"]}
        if names != {"api": {"App", "LIMIT", "Point", "add", "first", "many"}, "deep": {"down"}}:
            failed.append(f"the names given: {names}")
        plug = d / "plug.py"
        plug.write_text(RIGHT)
        with_file, without = image(d, "plug.py", "--against", "app.exports"), image(d, "plug.py")
        if isinstance(with_file, str) or with_file != without:
            failed.append(f"a module without a fault: {with_file if isinstance(with_file, str) else 'another image with the file'}")
        for text, line, message in WRONG:
            plug.write_text(text)
            got = image(d, "plug.py", "--against", "app.exports")
            if not isinstance(got, str) or f"plug.py:{line}:" not in got or message not in got:
                failed.append(f"{text!r}: expected line {line}: {message}; got {got if isinstance(got, str) else 'an image'}")
            if isinstance(image(d, "plug.py"), str):
                failed.append(f"{text!r} does not compile without --against either")
        plug.write_text(RIGHT)
        for what, text, message in (("no JSON", "{", "not JSON"), ("another file", "{}", 'no key "format"'), ("another version", json.dumps(given | {"version": 99}), "version 99 of this format"),
                                    ("a key more", json.dumps(given | {"more": 1}), 'unknown key "more"')):
            (d / "bad.exports").write_text(text)
            got = image(d, "plug.py", "--against", "bad.exports")
            if not isinstance(got, str) or message not in got:
                failed.append(f"{what}: expected {message!r}, got {got if isinstance(got, str) else 'an image'}")
        # the programs and plug-ins of the loading test
        count = 0
        for app in ("derive", "given"):
            out = d / f"{app}.shbc"
            code, said = run("build", "--vm", str(LOADING / f"{app}_app.py"), "--manifest-path", str(LOADING / f"{app}.toml"), "-o", str(out), cwd=ROOT)
            if code != 0:
                failed.append(f"{app}_app.py: {said}")
                continue
            for p in sorted((LOADING / "plugins").glob(f"{app}_*.py")):
                without = image(d, str(p))
                if isinstance(without, str):
                    continue
                count += 1
                with_file = image(d, str(p), "--against", str(out.with_suffix(".exports")))
                if with_file != without:
                    failed.append(f"{p.name}: {with_file if isinstance(with_file, str) else 'another image with the file'}")
    for f in failed:
        print("FAIL", f)
    print(f"{len(WRONG)} wrong modules, {count} of the loading test's: {len(failed)} failures")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
