# SPDX-License-Identifier: MIT
"""The image `snakehead vm --run` keeps (docs/build.md, "The image cache"): taken while the program is unchanged, and
not once anything it was made of is otherwise.

    python tests/vm_cache_test.py [--snakehead EXE]

A run that compiles writes its entry anew, one that takes it leaves it: the entry's file tells which happened.
"""
from __future__ import annotations

import argparse
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

from oracle import require_oracle

ROOT = Path(__file__).resolve().parent.parent
FAILED: list[str] = []


class Case:
    def __init__(self, snakehead: Path, top: Path, name: str) -> None:
        self.name, self.snakehead = name, snakehead
        self.dir = top / name
        self.cache = self.dir / "cache"
        self.dir.mkdir()
        self.env = dict(os.environ, SNAKEHEAD_CACHE_DIR=str(self.cache))
        self.env.pop("SNAKEHEAD_NO_CACHE", None)

    def write(self, name: str, text: str) -> None:
        (self.dir / name).parent.mkdir(parents=True, exist_ok=True)
        (self.dir / name).write_text(text, encoding="utf-8")

    def start(self, *args: str) -> subprocess.Popen[str]:
        return subprocess.Popen([str(self.snakehead), "vm", "--run", *args], cwd=self.dir, env=self.env,
                                stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)

    def entries(self) -> dict[str, int]:
        return {str(p): p.stat().st_ino for p in self.cache.glob("vm/*/image.key")}

    def run(self, hit: bool, out: str, *args: str, err: str = "") -> str:
        """Runs main.py; [hit]: whether the kept image must be the one run. Its standard error."""
        before = self.entries()
        p = self.start(*args, "main.py")
        got, errors = p.communicate(timeout=600)
        took = bool(before) and self.entries() == before
        self.check(p.returncode == 0 and got == out, f"printed {got!r} (status {p.returncode}), not {out!r}\n{errors}")
        self.check(took == hit, "the kept image was " + ("not taken" if hit else "taken"))
        self.check(err in errors, f"standard error {errors!r} has no {err!r}")
        return errors

    def check(self, ok: bool, why: str) -> None:
        if not ok:
            FAILED.append(f"{self.name}: {why}")


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    args = ap.parse_args()
    require_oracle("tests/vm_cache_test.py")
    with tempfile.TemporaryDirectory() as tmp:
        top = Path(tmp).resolve()

        def case(name: str) -> Case:
            return Case(args.snakehead.resolve(), top, name)

        c = case("module")
        c.write("main.py", "import helper\nprint(helper.f())\n")
        c.write("helper.py", "def f() -> int:\n    return 1\n")
        c.run(False, "1\n")
        c.run(True, "1\n")
        os.utime(c.dir / "helper.py", (1, 1))  # (another time, the same text)
        before = c.entries()
        p = c.start("main.py")
        c.check(p.communicate(timeout=600)[0] == "1\n" and c.entries() != {}, "a touched file")
        c.run(True, "1\n")  # (the entry has the new time now)
        c.check(before.keys() == c.entries().keys(), "a touched file made a second entry")
        c.write("helper.py", "def f() -> int:\n    return 2\n")  # (the same size)
        c.run(False, "2\n")
        c.run(True, "2\n")

        c = case("standard")
        std = c.dir / "std"
        shutil.copytree(ROOT / "stdlib", std)
        c.env["SNAKEHEAD_STDLIB"] = str(std)
        c.write("main.py", "import bisect\nprint(bisect.bisect_left([1, 3], 2))\n")
        c.run(False, "1\n")
        c.run(True, "1\n")
        with open(std / "bisect.py", "a", encoding="utf-8") as f:
            f.write("\n# changed\n")
        c.run(False, "1\n")

        c = case("shadow")
        c.write("main.py", "import bisect\nprint(bisect.bisect_left([1, 3], 2))\n")
        c.run(False, "1\n")
        c.write("bisect.py", "def bisect_left(a: list[int], x: int) -> int:\n    return 7\n")
        warned = c.run(False, "7\n", err="shadows it")
        again = c.run(True, "7\n", err="shadows it")  # (the warnings of the compile, again)
        c.check(warned == again, f"the warnings are {again!r}, were {warned!r}")

        c = case("build_file")
        c.write("main.py", "print(1)\n")
        c.run(False, "1\n")
        c.write("snakehead.build", "build()\n")  # (looked for, and was not there)
        c.run(False, "1\n")
        c.run(True, "1\n")

        c = case("option")
        c.write("main.py", "print(1)\n")
        c.run(False, "1\n")
        c.run(False, "1\n", "--no-opt")
        c.run(True, "1\n", "--no-opt")
        c.run(True, "1\n")

        c = case("damaged")
        c.write("main.py", "print(1)\n")
        c.run(False, "1\n")
        entry = Path(next(iter(c.entries())))
        whole = entry.read_bytes()
        for bad in (b"", whole[:len(whole) // 2], whole[:-1] + bytes([whole[-1] ^ 1]), b"snakehead vm image 1\nfile x\n" + whole):
            entry.write_bytes(bad)
            p = c.start("main.py")
            got, errors = p.communicate(timeout=600)
            c.check(got == "1\n" and p.returncode == 0, f"a damaged entry: {got!r} {errors}")
            c.check(entry.read_bytes() == whole or entry.read_bytes() != bad, "a damaged entry was kept")
        c.run(True, "1\n")

        c = case("two")
        c.write("main.py", "import json\nprint(json.dumps([1]))\n")
        both = [c.start("main.py") for _ in range(4)]
        for p in both:
            got, errors = p.communicate(timeout=600)
            c.check(got == "[1]\n" and p.returncode == 0, f"one of four at once: {got!r} {errors}")
        c.run(True, "[1]\n")

        c = case("off")
        c.env["SNAKEHEAD_NO_CACHE"] = "1"
        c.write("main.py", "print(1)\n")
        c.run(False, "1\n")
        c.check(not c.entries(), "SNAKEHEAD_NO_CACHE: an entry was kept")

        c = case("error")
        c.write("main.py", "x: int = 'a'\n")
        p = c.start("main.py")
        p.communicate(timeout=600)
        c.check(p.returncode != 0 and not c.entries(), "a program that does not compile was kept")

    for line in FAILED:
        print("FAIL", line)
    print(f"vm_cache_test: {len(FAILED)} failures")
    return 1 if FAILED else 0


if __name__ == "__main__":
    sys.exit(main())
