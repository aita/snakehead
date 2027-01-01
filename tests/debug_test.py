# SPDX-License-Identifier: MIT
"""The debugger views of snakehead::Int (runtime/debug/; docs/design/integers.md section 1, item
8): gdb's pretty-printer and lldb's summary show an int's value, of any size.

    python tests/debug_test.py [--snakehead PATH]

Builds tests/debug/ints.py (the dev profile, with debug information), stops in show() under gdb
and under lldb, each where it is installed, and reads its four parameters: -12345, 2**100 + 7,
-(3**50) and 13. Checks the reading of the word (int_value) for the small range's edges, the
bools and big ints of both signs without a debugger, and that snakehead.natvis is well-formed
XML whose type is snakehead::Int (Visual Studio is not run here).
"""
from __future__ import annotations

import argparse
import importlib.util
import shutil
import subprocess
import sys
import types
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DEBUG = ROOT / "runtime" / "debug"
PROGRAM = ROOT / "tests" / "debug" / "ints.py"
BUILD = ROOT / "build" / "debug"
WANT = {"a": -12345, "b": 2**100 + 7, "c": -(3**50), "d": 13}


def load(name: str, fake: str) -> types.ModuleType:
    """A view's module with a stand-in for the debugger's own (int_value needs none)."""
    sys.modules[fake] = types.SimpleNamespace(pretty_printers=[], SBError=object)  # type: ignore[assignment]
    spec = importlib.util.spec_from_file_location(name, DEBUG / f"{name}.py")
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def words_of(value: object) -> tuple[int, tuple[int, list[int]] | None]:
    """The word of a value, and the Big it points to (size, digits) when it is big."""
    if value is False:
        return 3, None
    if value is True:
        return 7, None
    assert isinstance(value, int)
    if -(2**62) <= value < 2**62:
        return value * 2, None
    mag, digits = abs(value), []
    while mag:
        digits.append(mag & (2**30 - 1))
        mag >>= 30
    return 0x1000 + 1, (-len(digits) if value < 0 else len(digits), digits)


def check_words() -> list[str]:
    bad = []
    for name, fake in (("snakehead_gdb", "gdb"), ("snakehead_lldb", "lldb")):
        module = load(name, fake)
        for value in (0, 1, -1, 2**62 - 1, -(2**62), 2**62, -(2**62) - 1, 2**64, -(2**100) + 3, 10**40, False, True):
            word, big = words_of(value)
            got = module.int_value(word, lambda address, big=big: big)
            if got != value or type(got) is not type(value):
                bad.append(f"{name}.int_value of {value!r}: {got!r}")
    return bad


def check_natvis() -> list[str]:
    root = ET.parse(DEBUG / "snakehead.natvis").getroot()
    names = [t.get("Name") for t in root.iter("{http://schemas.microsoft.com/vstudio/debugger/natvis/2010}Type")]
    return [] if names == ["snakehead::Int"] else [f"snakehead.natvis: types {names}"]


def read(text: str, pattern: str) -> dict[str, str]:
    out = {}
    for line in text.splitlines():
        for name in WANT:
            for prefix in (f"{name} = ", f"(snakehead::Int) {name} = ", f"(int64_t) {name} = "):
                if line.strip().startswith(prefix) and pattern in line:
                    out[name] = line.strip()[len(prefix):].strip()
    return out


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    args = ap.parse_args()
    bad = check_words() + check_natvis()
    print("int_value and snakehead.natvis:", "ok" if not bad else "DIFFERENT")
    debuggers = [d for d in ("gdb", "lldb") if shutil.which(d)]
    if debuggers:
        b = subprocess.run([str(args.snakehead), "build", str(PROGRAM), "--build-dir", str(BUILD)], capture_output=True, text=True)
        exes = sorted(BUILD.glob("*/ints.exe")) + sorted(BUILD.glob("*/ints"))
        if b.returncode != 0 or not exes:
            print(b.stdout + b.stderr)
            print("FAIL building tests/debug/ints.py")
            return 1
        exe = str(exes[0])
        for d in debuggers:
            if d == "gdb":
                cmd = ["gdb", "-q", "-batch", "-ex", f"source {DEBUG / 'snakehead_gdb.py'}", "-ex", "break snk::ints::show",
                       "-ex", "run", "-ex", "info args", exe]
            else:
                cmd = ["lldb", "-b", "-o", f"command script import {DEBUG / 'snakehead_lldb.py'}",
                       "-o", "breakpoint set -f ints.cpp -p 'a\\)? \\+ b'", "-o", "run", "-o", "frame variable a b c d", exe]
            r = subprocess.run(cmd, capture_output=True, text=True, timeout=300)
            got = read(r.stdout, "")
            want = {k: str(v) for k, v in WANT.items()}
            ok = got == want
            print(f"{d}:", "ok" if ok else "DIFFERENT")
            if not ok:
                bad.append(f"{d}: {got} (want {want})\n{r.stdout[-2000:]}{r.stderr[-2000:]}")
    else:
        print("no gdb or lldb on PATH: the debuggers are not run")
    for b_ in bad:
        print(b_)
    print("\nAll as expected." if not bad else "\n**Differences found.**")
    return 0 if not bad else 1


if __name__ == "__main__":
    sys.exit(main())
