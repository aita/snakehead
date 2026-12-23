# SPDX-License-Identifier: MIT
"""The runtime's core stays in mini-C++'s system profile, as far as a compiler and a search can say
(docs/design/mini-cpp.md, section 7), until a reader of the language exists.

    python tests/system_profile_test.py [--cc clang|gcc|emscripten]...

For each unit of the core (runtime/src/core_*.cpp), with each compiler (default: clang and gcc):

- it compiles with -fno-exceptions -fno-rtti -fno-threadsafe-statics, without a warning;
- its undefined symbols are the core's own (snk_...), what it asks of its host (snk_rt_...), and a
  short list of C's (LIBC);
- a program of the units and tests/system/host.c, which is C, links with the C driver, without a C++
  library, and runs.

And the words that have no place in the profile (REFUSED) are not in the units, nor in the headers
of the core (runtime/include/snakehead/core/*.hpp), comments and texts left out. snakehead/low.hpp is
where casts, pointer arithmetic and built-ins are, so it is not searched.
"""
from __future__ import annotations

import argparse
import re
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RUNTIME = ROOT / "runtime"
UNITS = sorted((RUNTIME / "src").glob("core_*.cpp"))
HEADERS = sorted((RUNTIME / "include" / "snakehead" / "core").glob("*.hpp"))
HOST = ROOT / "tests" / "system" / "host.c"
OUT = ROOT / "build" / "system_profile"

# the driver for C++ and the one for C, and the symbols' reader
COMPILERS = {"clang": ("clang++", "clang", "nm"), "gcc": ("g++", "gcc", "nm"), "emscripten": ("em++", "emcc", "emnm")}
FLAGS = ["-O2", "-Wall", "-Wextra", "-Werror", "-ffp-contract=off", f"-I{RUNTIME / 'include'}",
         # (a distribution's hardening calls functions of its own)
         "-U_FORTIFY_SOURCE", "-fno-stack-protector"]
CXX_FLAGS = ["-std=c++20", "-fno-exceptions", "-fno-rtti", "-fno-threadsafe-statics"]

# what a unit may take from C. (free, malloc and memchr are not in the note's list: docs/design/c-core.md)
LIBC = {"memcpy", "memmove", "memset", "memcmp", "memchr", "malloc", "free",
        "bcmp",   # what clang makes of a memcmp whose order is not read
        "__stack_pointer"}   # (WebAssembly's, a global of every unit)

REFUSED = [r"\btemplate\b", r"\bnew\b", r"\bdelete\b", r"\breinterpret_cast\b", r"\bconst_cast\b", r"\bdynamic_cast\b", r"\bgoto\b",
           r"\bstd::", r"\btry\b", r"\bcatch\b", r"\bthrow\b", r"\bvirtual\b", r"(?<!enum )\bclass\b", r"\boperator\b", r"\btypeid\b",
           r"\bauto\b", r"\bsetjmp\b", r"\blongjmp\b", r"\b__builtin_\w+", r"\[[&=]?\]\s*[({]", r"\[&", r"\*\w+\+\+", r"\bfallthrough\b"]


def code_of(path: Path) -> list[str]:
    """The file's lines without comments and the contents of texts."""
    text = path.read_text(encoding="utf-8")

    def blank(m: re.Match[str]) -> str:
        s = m.group(0)
        return '""' if s[0] == '"' else "''" if s[0] == "'" else "\n" * s.count("\n")

    return re.sub(r'//[^\n]*|/\*.*?\*/|"(?:\\.|[^"\\\n])*"|\'(?:\\.|[^\'\\\n])+\'', blank, text, flags=re.S).split("\n")


def refused_words() -> list[str]:
    return [f"{path.relative_to(ROOT)}:{n}: {m.group(0)!r} is not in the system profile"
            for path in UNITS + HEADERS for n, line in enumerate(code_of(path), 1)
            for word in REFUSED if (m := re.search(word, line))]


def run(cmd: list[str]) -> subprocess.CompletedProcess[str]:
    return subprocess.run(cmd, capture_output=True, text=True, check=False)


def built(cc: str) -> list[str]:
    cxx, c, nm = COMPILERS[cc]
    out = OUT / cc
    out.mkdir(parents=True, exist_ok=True)
    fails: list[str] = []
    objects: list[str] = []
    for unit in UNITS:
        obj = str(out / (unit.stem + ".o"))
        r = run([cxx, *CXX_FLAGS, *FLAGS, "-c", str(unit), "-o", obj])
        if r.returncode != 0:
            fails.append(f"{cc}: {unit.name} does not compile\n{r.stderr}")
            continue
        objects.append(obj)
        r = run([nm, "-u", obj])
        symbols = {line.split()[-1] for line in r.stdout.splitlines() if " U " in f" {line.strip()} "}
        if r.returncode != 0:
            fails.append(f"{cc}: {nm} failed on {unit.name}\n{r.stderr}")
        fails += [f"{cc}: {unit.name} takes {s}, which is neither the core's nor on C's list"
                  for s in sorted(symbols) if not s.startswith("snk_") and s not in LIBC]
    if fails:
        return fails
    host = str(out / "host.o")
    exe = str(out / ("host.js" if cc == "emscripten" else "host"))
    for cmd in ([c, "-std=c11", *FLAGS, "-c", str(HOST), "-o", host], [c, *objects, host, "-o", exe]):
        r = run(cmd)
        if r.returncode != 0:
            return [f"{cc}: {' '.join(cmd[:1])} does not build the core with a host in C\n{r.stderr}"]
    r = run(["node", exe] if cc == "emscripten" else [exe])
    return [] if r.returncode == 0 else [f"{cc}: the core with a host in C: exit status {r.returncode}\n{r.stdout}{r.stderr}"]


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--cc", action="append", choices=sorted(COMPILERS))
    args = ap.parse_args()
    if not UNITS or not HEADERS:
        print("FAIL no units of the core found")
        return 1
    fails = refused_words()
    checked = []
    for cc in args.cc or ["clang", "gcc"]:
        if shutil.which(COMPILERS[cc][0]) is None:
            if args.cc:
                fails.append(f"{cc}: {COMPILERS[cc][0]} is not on PATH")
            else:
                print(f"skipped {cc}: {COMPILERS[cc][0]} is not on PATH")
            continue
        fails += built(cc)
        checked.append(cc)
    for f in fails:
        print("FAIL", f)
    print(f"{len(UNITS)} units and {len(HEADERS)} headers of the core, built with {', '.join(checked) or 'nothing'}: "
          f"{'in the system profile' if not fails else f'{len(fails)} failure(s)'}")
    return 1 if fails or not checked else 0


if __name__ == "__main__":
    sys.exit(main())
