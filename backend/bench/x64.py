# SPDX-License-Identifier: MIT
"""Loops of numbers as machine code of `snkx64`, against the same MIR through C and clang, and the VM with its JIT.
The fastest of nine runs, milliseconds; and how long it took to compile, under CPython.

    python bench/x64.py SHVM [--show NAME]
"""

from __future__ import annotations

import argparse
import ctypes
import re
import subprocess
import sys
import tempfile
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE.parent), str(HERE.parent / "tests"), str(HERE)]

import any_test
from anys import RUNTIME, runtime
from py_runtime import load_image
from py_test import COMPILER, ROOT, passes
from x64_test import Code

from snkbe.cgen import COptions, mangle, write_c
from snkbe.ir import Module
from snkbe.passes import run_passes
from snkbe.table import Table, core_table
from snkpy.front import T_ANY, translate
from snkpy.image import FLOAT, INT, Image
from snkpy.ops import extend
from snkx64.emit import compile_module

RUNS = [
    ("typed", "int_loop", "(4500000,)"), ("typed", "float_loop", "(9000000,)"), ("typed", "fib", "(30,)"),
    ("anys", "poly", "(6000000, 1, 7)"), ("anys", "poly", "(6000000, 0.5, 7)"), ("anys", "collatz", "(1, 100000)"),
    ("anys", "mandel", "(800, 40, 2.0, 100)"), ("anys", "turns", "(6000000, 0)"),
]  # fmt: skip
PARTS = [
    "int_loop",
    "float_loop",
    "",
    "poly_int",
    "poly_float",
    "collatz",
    "mandel",
    "turns",
]


def ready(
    image: Image, table: Table, name: str, call: str, guarded: bool
) -> tuple[Module, str, list[object]]:
    args = list(eval(call))
    seen: any_test.Seen = {}
    if name in any_test.CALLS:
        seen, _ = any_test.recorded(image, table, name)
        link = any_test.find(image, name, args)
    else:
        link = f"typed.{name}"
    m = translate(image, table, [link], guarded, seen=seen)
    run_passes(m, table, passes({}, [0.0]))
    return m, link, args


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("shvm")
    ap.add_argument("--show")
    opts = ap.parse_args()
    table = core_table()
    extend(table)
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp)
        data, _ = any_test.make_image(COMPILER, folder)
        images = {"anys": load_image(data)}
        times: dict[str, float] = {}
        for file, k in [("typed", 3), ("anys", 20)]:
            path = folder / f"{file}.shbc"
            subprocess.run(
                [COMPILER, "vm", ROOT / f"bench/vm_jit/{file}.py", "-o", path],
                check=True,
                capture_output=True,
            )
            if file == "typed":
                images[file] = load_image(path.read_bytes())
            for _ in range(5):
                done = subprocess.run(
                    [opts.shvm, path, str(k)],
                    capture_output=True,
                    text=True,
                    check=True,
                )
                for part, s in re.findall(r"part (\w+): ([\d.]+) s", done.stderr):
                    times[part] = min(times.get(part, 1e9), float(s) * 1e3)
        print(
            f"{'':28} {'VM + JIT':>8} | {'general: x64':>12} {'clang':>6} | {'guarded: x64':>12} {'clang':>6} | compile ms, bytes"
        )
        for (file, name, call), part in zip(RUNS, PARTS):
            image = images[file]
            row: list[str] = []
            note = ""
            for guarded in [False, True]:
                m, link, args = ready(image, table, name, call, guarded)
                f = image.functions[link]
                start = time.perf_counter()
                code, starts, symbols = compile_module(m)
                spent = (time.perf_counter() - start) * 1e3
                c = write_c(
                    m, table, COptions(prefix="x_")
                )  # (it changes the module: what C has not becomes calls)
                (folder / "a.c").write_text(c + RUNTIME + runtime(c))
                lib = folder / f"{name}{guarded}{len(row)}{len(call)}.so"
                subprocess.run(
                    [
                        "clang",
                        "-O2",
                        "-w",
                        "-shared",
                        "-fPIC",
                        "-ffp-contract=off",
                        folder / "a.c",
                        "-o",
                        lib,
                        "-lm",
                    ],
                    check=True,
                )
                loaded = ctypes.CDLL(str(lib))
                patched = bytearray(code)
                for at, symbol in symbols:
                    address = ctypes.cast(loaded[symbol], ctypes.c_void_p).value or 0
                    patched[at : at + 8] = address.to_bytes(8, "little")
                fn = m.function(link)
                assert fn is not None
                ours = Code(bytes(patched), starts).function(fn)
                theirs = type(ours)((f"x_{mangle(link)}", loaded))
                words: list[object] = []
                for i, x in enumerate(args):
                    t = image.types[f.params[i]]
                    if t == T_ANY:
                        w = 0xFFFF << 48 | x & (1 << 48) - 1  # type: ignore[operator]
                        words.append(w - (1 << 64))
                    else:
                        words.append(2 * x if t == [INT] else x)  # type: ignore[operator]
                results: list[object] = []
                for g in [ours, theirs]:
                    best = 1e9
                    for _ in range(9):
                        start = time.perf_counter()
                        r = g(*words)
                        best = min(best, (time.perf_counter() - start) * 1e3)
                    results.append(r.a)
                    row.append(f"{best:.1f}")
                if results[0] != results[1]:
                    raise SystemExit(f"{name}{call}: {results}")
                own = sorted([*starts.values(), len(code)])
                size = own[own.index(starts[link]) + 1] - starts[link]
                note += f" {spent:.0f}, {size}"
                if opts.show == name and guarded:
                    (folder / "x.bin").write_bytes(
                        code[starts[link] : starts[link] + size]
                    )
                    print(
                        subprocess.run(
                            [
                                "objdump",
                                "-D",
                                "-b",
                                "binary",
                                "-mi386:x86-64",
                                folder / "x.bin",
                            ],
                            capture_output=True,
                            text=True,
                        ).stdout
                    )
            vm = f"{times[part]:.1f}" if part else ""
            print(
                f"{name + call:28} {vm:>8} | {row[0]:>12} {row[1]:>6} | {row[2]:>12} {row[3]:>6} |{note}"
            )
    assert FLOAT


if __name__ == "__main__":
    main()
