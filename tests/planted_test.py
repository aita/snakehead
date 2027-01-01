# SPDX-License-Identifier: MIT
"""The checks that share one build (CI job corpus-clang-checks) each still find their fault.

    python tests/planted_test.py [--snakehead PATH] [--keep DIR]

corpus_test --store-entry -X assert-ranges builds every program once with two checks on, beside what every dev build
has (freed cells filled with a pattern). A check that another hides would pass for ever, so here each has a fault of its
kind planted in a copy of the runtime, and a program that meets it must end in that check's error with all of them on:

- ord() gives more than the compiler proved of it: -X assert-ranges;
- a list that shared objects refer to takes an element without publishing it: the store entry's cycle at the end;
- a list's element is given back while the list holds it: the pattern, where the element is read.

The runtime as it is must pass, and each planted one without its check must not show that check's error, so that it is the
check that finds it. It takes a runtime's build for each.
"""
from __future__ import annotations

import argparse
import os
import shutil
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from typing import NamedTuple

ROOT = Path(__file__).resolve().parent.parent
STORE_ENTRY = "-DSNAKEHEAD_GC_STORE_ENTRY"
NO_PATTERN = "-DSNAKEHEAD_GC_POISON=0"


class Fault(NamedTuple):
    name: str
    file: str       # of the runtime
    was: str        # (once in it)
    planted: str
    program: str
    output: str     # CPython's
    error: str      # what the check says, or "" where it shows as a wrong output or a crash
    without: tuple[str, list[str]]   # the flags for the runtime and the options of a build without that check


PROGRAM_ORD = """\
def last(s: str) -> int:
    n = 0
    for c in s:
        n = ord(c)
    return n


print(last("ab"))
"""
# (the list is walked by a collection first: what goes into a published object that none has walked yet, that walk publishes)
PROGRAM_SHARED = """\
import gc

ITEMS: list[list[int]] = [[0]]


def main() -> None:
    gc.collect()
    ITEMS.append([1, 2, 3])
    print(ITEMS)


main()
"""
PROGRAM_HELD = """\
def main() -> None:
    items: list[list[int]] = []
    items.append([1, 2, 3])
    print(items)


main()
"""

FAULTS = [
    Fault("a range", "include/snakehead/str.hpp", "    return code;\n}\n\nstr chr_unchecked(", "    return code + 0x200000;\n}\n\nstr chr_unchecked(",
          PROGRAM_ORD, "98\n", "a range the compiler proved does not hold", (STORE_ENTRY, [])),
    # (as it was before lists published what a change in place stores)
    Fault("the store entry", "include/snakehead/list.hpp", "#if defined(SNAKEHEAD_THREADS_RACY) || !defined(SNAKEHEAD_THREADS)\n        return stored(o_, value);\n",
          "#if defined(SNAKEHEAD_THREADS_RACY)\n        return stored(o_, value);\n",
          PROGRAM_SHARED, "[[0], [1, 2, 3]]\n", "a store passed the store entry by", ("", ["-X", "assert-ranges"])),
    Fault("a freed cell", "include/snakehead/list.hpp", "        o_->items.push_back_unshared(in_place(value));\n",
          "        o_->items.push_back_unshared(in_place(value));\n        if constexpr (requires { value.object(); })\n            snakehead::gc::release(value.object());\n",
          PROGRAM_HELD, "[[1, 2, 3]]\n", "", (f"{STORE_ENTRY} {NO_PATTERN}", ["-X", "assert-ranges"])),
]


def build_and_run(snakehead: Path, runtime: Path, program: Path, out: Path, flags: str, options: list[str]) -> tuple[int, str, str]:
    env = {**os.environ, "SNAKEHEAD_CLANG_FLAGS": flags, "SNAKEHEAD_NO_CACHE": "1"}
    b = subprocess.run([str(snakehead), "build", str(program), "--cc", "clang", "-X", f"runtime={str(runtime)}", "--build-dir", str(out), *options],
                       capture_output=True, text=True, env=env)
    if b.returncode != 0:
        raise SystemExit(f"planted_test: {program.name} does not build:\n{b.stdout[-1000:]}{b.stderr[-3000:]}")
    r = subprocess.run([b.stdout.strip().splitlines()[-1]], capture_output=True, text=True, errors="replace", timeout=120)
    return r.returncode, r.stdout, r.stderr


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--keep", type=Path, help="leave the runtimes and the programs in this directory")
    args = ap.parse_args()
    with tempfile.TemporaryDirectory() as tmp:
        work = args.keep or Path(tmp)
        work.mkdir(parents=True, exist_ok=True)

        def one(k: int) -> str:
            """What is wrong with fault k, or nothing; of the first, the runtime as it is too."""
            fault = FAULTS[k]
            here = work / str(k)
            here.mkdir(exist_ok=True)
            program = here / "program.py"
            program.write_text(fault.program, encoding="utf-8")
            if k == 0:
                for i, f in enumerate(FAULTS):
                    whole = here / f"whole_{i}.py"
                    whole.write_text(f.program, encoding="utf-8")
                    code, out, err = build_and_run(args.snakehead, ROOT / "runtime", whole, here / "whole", STORE_ENTRY, ["-X", "assert-ranges"])
                    if (code, out) != (0, f.output):
                        return f"the runtime as it is, the program for {f.name}: exit status {code}, output {out!r}\n{err[-1000:]}"
            runtime = here / "runtime"
            shutil.copytree(ROOT / "runtime", runtime, ignore=shutil.ignore_patterns("__pycache__"), dirs_exist_ok=True)
            source = runtime / fault.file
            text = source.read_text(encoding="utf-8")
            if text.count(fault.was) != 1:
                return f"{fault.name}: runtime/{fault.file} has the text to change {text.count(fault.was)} times, not once"
            source.write_text(text.replace(fault.was, fault.planted), encoding="utf-8")
            code, out, err = build_and_run(args.snakehead, runtime, program, here / "all", STORE_ENTRY, ["-X", "assert-ranges"])
            if code == 0 and out == fault.output:
                return f"{fault.name}: not found with all the checks on"
            if fault.error not in err:
                return f"{fault.name}: another error than its check's: exit status {code}, output {out!r}\n{err[-1000:]}"
            code, out, err = build_and_run(args.snakehead, runtime, program, here / "without", *fault.without)
            if fault.error and fault.error in err or not fault.error and (code, out) != (0, fault.output):
                return f"{fault.name}: found without its check too: exit status {code}, output {out!r}\n{err[-1000:]}"
            return ""

        with ThreadPoolExecutor(2) as pool:   # (each build is parallel itself)
            wrong = list(pool.map(one, range(len(FAULTS))))
    for fault, text in zip(FAULTS, wrong):
        print(f"FAIL {text}" if text else f"ok   {fault.name}: found, and by its check")
    return 1 if any(wrong) else 0


if __name__ == "__main__":
    sys.exit(main())
