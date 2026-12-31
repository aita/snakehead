#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""The C++ of the standard library that all development builds share (docs/design/check-cache.md, 7).

    python tests/shared_library_test.py [--shard K/N] [--fraction N] [-j N] [NAME ...]

The four texts are made, twice, and are the same each time. Then for programs of the tests that import something:

- the C++ of each standard module is the shared text, byte for byte, or one of the program's own with a reason told (--explain);
- no module that takes the shared text imports one with a text of its own: the shared one was made without it;
- all of a program's modules are the shared ones in at least 7 of 10 programs.

Then the reasons for a text of its own, each with a program that must have it: a method that a class of the program's overrides, a module
that is written for each program. That these programs, and all others, run as in CPython is tests/corpus_test.py's to say, whose builds are
development builds.
"""
from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import shard

ROOT = Path(__file__).resolve().parent.parent
SNAKEHEAD = ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"
KINDS = ["typed", "typed-threads", "dynamic", "dynamic-threads"]
IMPORTS = re.compile(r"^\s*(?:import|from) (?!__future__|typing|dataclasses|enum|sys\b)", re.M)
OWN = re.compile(r"^(\S+): C\+\+ of this program's own: (.*)$", re.M)

OVERRIDES = '''\
import json
import threading


class Quiet(threading.Thread):
    def run(self) -> None:
        print("mine")


t = Quiet()
t.start()
t.join()
'''


def run(exe: Path, *words: str, **env: str) -> subprocess.CompletedProcess[bytes]:
    base = {k: v for k, v in os.environ.items() if not k.startswith("SNAKEHEAD")} | {"SNAKEHEAD_STDLIB": str(ROOT / "stdlib")}
    return subprocess.run([str(exe), *words], cwd=ROOT, env=base | env, capture_output=True, timeout=600)


def texts(d: Path) -> dict[str, bytes]:
    return {p.name: p.read_bytes() for p in d.iterdir()}


def includes(text: bytes) -> set[str]:
    return {m.decode() for m in re.findall(rb'^#include "([^"/]+)\.hpp"', text, re.M)}


def outside(files: dict[str, bytes]) -> list[str]:
    """The headers that a file includes and its unit does not import: a program that takes the unit would not have them."""
    imports: dict[str, list[str]] = {}
    for line in files["made"].decode().splitlines():
        words = line.split()
        if words[0] == "unit":
            imports[words[1]] = words[2:]

    def closure(unit: str, seen: set[str]) -> set[str]:
        for d in imports.get(unit, []):
            if d not in seen:
                seen.add(d)
                closure(d, seen)
        return seen

    return [f"{n} includes {sorted(more)}, which its unit does not import" for n, t in files.items() if n.endswith((".hpp", ".cpp"))
            for more in [includes(t) - closure(n[:-4], {n[:-4]})] if more]


class Library:
    def __init__(self, exe: Path, d: Path) -> None:
        self.exe, self.dir = exe, d
        self.files = {k: texts(d / k) for k in KINDS}

    def cpp(self, source: str, out: Path) -> tuple[int, dict[str, str], dict[str, bytes], str]:
        """The exit code, the modules with a text of their own and why, the files, what was said."""
        r = run(self.exe, "emit", "cpp", source, "-o", str(out), "--explain", SNAKEHEAD_LIBRARY_SHARED="1", SNAKEHEAD_LIBRARY_CPP=str(self.dir), SNAKEHEAD_NO_CACHE="1")
        return r.returncode, dict(OWN.findall(r.stdout.decode())), {n: t for n, t in texts(out).items() if n.endswith((".hpp", ".cpp"))}, r.stderr.decode()

    def check(self, source: str) -> tuple[str | None, bool]:
        """What is wrong, and whether every standard module's text is the shared one."""
        with tempfile.TemporaryDirectory() as tmp:
            code, own, files, said = self.cpp(source, Path(tmp))
            if code != 0:
                return None, True   # (a program that is refused: rejects_test.py)
            if "that failed" in said:
                return f"{source}: {said}", False
            std = {n for n, t in files.items() if b"Snakehead source: stdlib/" in t[:200] or re.match(rb"// Snakehead source: \S*/stdlib/", t)}
            shared = {n for n in std if any(k.get(n) == files[n] for k in self.files.values())}
            for n in sorted(std - shared):
                if n[:-4] not in own:
                    return f"{source}: {n} is neither the shared text nor said to be the program's own", False
            for n in sorted(shared):
                if n[:-4] in own:
                    continue   # (a text that came out the same)
                for m in includes(files[n]) & own.keys():
                    return f"{source}: {n} is the shared text and includes {m}, which is not: {own[m]}", False
            return None, not own


def main() -> int:
    ap = argparse.ArgumentParser(description=(__doc__ or "").split("\n")[0])
    ap.add_argument("names", nargs="*", metavar="NAME", help="programs whose path under tests/ has one of these in it (default: all)")
    ap.add_argument("--snakehead", type=Path, default=SNAKEHEAD)
    ap.add_argument("--fraction", type=int, default=1, metavar="N", help="every N-th program")
    ap.add_argument("-j", type=int, default=os.cpu_count() or 2)
    shard.add_option(ap)
    args = ap.parse_args()
    exe = args.snakehead.resolve()
    failed: list[str] = []
    with tempfile.TemporaryDirectory() as tmp:
        dirs = [Path(tmp, "a"), Path(tmp, "somewhere", "else")]
        for d in dirs[: 2 if args.shard.k == 1 else 1]:
            r = run(exe, "prebuild", "-o", str(d), "-j", str(args.j), SNAKEHEAD_NO_CACHE="1")
            if r.returncode != 0:
                print("FAIL prebuild:", r.stdout.decode(), r.stderr.decode())
                return 1
        lib = Library(exe, dirs[0])
        if args.shard.k == 1:
            for k in KINDS:
                other = texts(dirs[1] / k)
                failed += [f"{k}/{n} is another text the second time" for n in sorted(other.keys() | lib.files[k].keys()) if other.get(n) != lib.files[k].get(n)]
            failed += [f"{k}: {wrong}" for k in KINDS for wrong in outside(lib.files[k])]
            here = str(ROOT).encode()
            failed += [f"{k}/{n} names the module that stands for the library's users" for k in KINDS for n, t in lib.files[k].items() if b"snk_library" in t]
            failed += [f"{k}/{n} names the directory it was made in" for k in KINDS for n, t in lib.files[k].items() if here in t or tmp.encode() in t]
            program = Path(tmp, "overrides.py")
            program.write_text(OVERRIDES)
            out = Path(tmp, "out")
            out.mkdir()
            _, own, files, said = lib.cpp(str(program), out)
            if "threading" not in own or "json" in own:
                failed.append(f"a method of Thread's is overridden: threading must have a text of the program's own and json not: {own} {said}")
            if files.get("json.hpp") != lib.files["dynamic-threads"]["json.hpp"]:
                failed.append("json beside a module with a text of its own is not the shared one")
        programs = [p for d in ("cases", "corpus", "infer", "modules") for p in sorted((ROOT / "tests" / d).rglob("*.py"))
                    if IMPORTS.search(p.read_text(encoding="utf-8", errors="replace"))]
        programs = args.shard.of([p for p in programs if not args.names or any(n in p.as_posix() for n in args.names)][:: args.fraction])
        with ThreadPoolExecutor(args.j) as pool:
            found = list(pool.map(lambda p: lib.check(str(p.relative_to(ROOT))), programs))
    failed += [w for w, _ in found if w]
    whole = sum(all_shared for _, all_shared in found)
    if len(found) >= 50 and whole < 0.7 * len(found):
        failed.append(f"only {whole} of {len(found)} programs share all of the library")
    for f in failed:
        print("FAIL", f)
    print(f"{len(found)} programs, {whole} of them with the shared text of every standard module; {len(failed)} failures")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
