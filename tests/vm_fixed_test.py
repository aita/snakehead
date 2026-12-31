# SPDX-License-Identifier: MIT
"""The VM's JIT on fixed widths and strs (docs/design/jit.md, 5): random arithmetic of 8, 16 and 32 bits with operands past 64, f32() at its ends, and strs
of 0 to 70 characters compared; interpreted, compiled at once and in the middle, against CPython.

    python tests/vm_fixed_test.py [--shvm SHVM] [--snakehead EXE] [--seeds 30]
"""
from __future__ import annotations

import argparse
import concurrent.futures
import os
import random
import subprocess
import sys
import tempfile
from pathlib import Path

from oracle import require_oracle

ROOT = Path(__file__).resolve().parent.parent
WIDTHS = {"i8": (-(2**7), 2**7 - 1), "u8": (0, 2**8 - 1), "i16": (-(2**15), 2**15 - 1), "u16": (0, 2**16 - 1), "i32": (-(2**31), 2**31 - 1), "u32": (0, 2**32 - 1)}
WAYS = ["off", "1", "7"]


def program(r: random.Random) -> str:
    out = ["from snakehead import f32, i8, i16, i32, u8, u16, u32", "", ""]
    calls = []
    for t, (low, high) in WIDTHS.items():
        def e(d: int, t: str = t) -> str:
            if d == 0 or r.random() < 0.2:
                return r.choice(["a", "b", "c", f"{t}(n)", f"{t}({r.choice([0, 1, 3, 77])})"])
            k = r.randrange(9)
            if k < 7:
                return f"({e(d - 1)} {r.choice('+-*&|^')} {e(d - 1)})"
            return f"(-{e(d - 1)})" if k == 7 else f"{t}(int({e(d - 1)}) * 3 + n)"
        out += [f"def f_{t}(xs: list[{t}], n: int) -> int:", f"    a = {t}(1)", f"    b = {t}(n)", f"    c = {t}(5)", "    s = 0", "    for x in xs:",
                f"        a = {e(3)}", f"        b = {e(2)} + x", f"        c = {e(3)}", "        s = (s * 31 + int(a) + int(b) * 7 - int(c)) % 1000000007", "    return s", "", ""]
        ends = [low, high, 0, 1, high // 2, high - 1, low + 1, *(r.randint(low, high) for _ in range(30))]
        for n in (0, 1, -1, 2**31, 2**62 - 1, 2**62, 2**64 + 3, -(2**70), r.randint(-(2**66), 2**66)):
            calls.append(f"f_{t}([{t}(v) for v in [{', '.join(map(str, ends))}]], {n})")
    out += ["def g(xs: list[float]) -> str:", "    out = []", "    for x in xs:", "        try:", "            y = f32(x)", "            out.append(repr(float(y)) + ' ' + repr(float(f32(y * y))))",
            "        except OverflowError as e:", "            out.append(str(e))", "    return ' '.join(out)", "", ""]
    floats = ["0.1", "-0.0", "1e-46", "1e38", "3.4028235677973366e38", "3.5e38", "-1e300", "float('inf')", "float('-inf')", "float('nan')", *(repr(r.uniform(-1e20, 1e20)) for _ in range(20))]
    calls.append(f"g([{', '.join(floats)}])")
    out += ["def same(xs: list[str], ys: list[str]) -> int:", "    t = 0", "    for i in range(len(xs)):", "        for y in ys:", "            t = (t * 2 + (1 if xs[i] == y else 0)) % 1000000007",
            "            if xs[i] != y:", "                t += 1", "    return t", "", ""]
    texts = [""]
    for n in (1, 2, 3, 4, 5, 7, 8, 9, 15, 16, 17, 31, 32, 33, 70):
        base = "".join(r.choice("abcé☃" if n % 3 == 0 else "abc") for _ in range(n))
        texts += [base, base[:-1] + "z", "z" + base[1:], base[:n // 2] + "z" + base[n // 2 + 1:]]
    text = repr("|".join(texts))
    calls += [f"same({text}.split('|'), [''.join(list(x)) for x in {text}.split('|')])", f"hashed({text}.split('|'), {text}.split('|'))"]
    out += ["def hashed(xs: list[str], ys: list[str]) -> int:   # (the hashes of both are known)", "    return len({x: 1 for x in xs}) + len({y: 1 for y in ys}) + same(xs, ys)", "", ""]
    return "\n".join([*out, *(line for k, c in enumerate(calls) for line in (f"def call{k}() -> None:", f"    print({c})", f"    print({c})", "", "")),
                      "def main() -> None:", *(f"    call{k}()" for k in range(len(calls))), "", "", "main()", ""])


def check(seed: int, a: argparse.Namespace, tmp: Path) -> str:
    src = tmp / f"p{seed}.py"
    src.write_text(program(random.Random(seed)), encoding="utf-8")
    want = subprocess.run([sys.executable, str(src)], capture_output=True, text=True, env=dict(os.environ, PYTHONPATH=str(ROOT / "cpython-compat")))
    if want.returncode != 0:
        return f"CPython: {want.stderr[-300:]}"
    image = src.with_suffix(".shbc")
    made = subprocess.run([str(a.snakehead), "build", "--vm", str(src), "-o", str(image)], capture_output=True, text=True)
    if made.returncode != 0:
        return f"does not compile: {made.stderr[-300:]}"
    for way in WAYS:
        got = subprocess.run([str(a.shvm), str(image)], capture_output=True, text=True, env={**os.environ, "SNAKEHEAD_VM_JIT": way}, timeout=120)
        if got.stdout != want.stdout or got.returncode != 0:
            lines = [(k, x[:80], y[:80]) for k, (x, y) in enumerate(zip(want.stdout.splitlines(), got.stdout.splitlines())) if x != y][:1]
            return f"JIT={way}: exit {got.returncode} {lines} {got.stderr[-200:]}"
    return ""


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--shvm", type=Path, help="(default: built, runtime/vm/build.py)")
    ap.add_argument("--seeds", type=int, default=30)
    ap.add_argument("--first", type=int, default=0)
    a = ap.parse_args()
    require_oracle("tests/vm_fixed_test.py")
    if a.shvm is None:
        built = subprocess.run([sys.executable, str(ROOT / "runtime" / "vm" / "build.py")], capture_output=True, text=True)
        if built.returncode != 0:
            print(built.stdout + built.stderr)
            return 1
        a.shvm = Path(built.stdout.strip().splitlines()[-1])
    failures = 0
    with tempfile.TemporaryDirectory() as t, concurrent.futures.ThreadPoolExecutor(os.cpu_count()) as pool:
        seeds = range(a.first, a.first + a.seeds)
        for seed, why in zip(seeds, pool.map(lambda s: check(s, a, Path(t)), seeds)):
            if why:
                failures += 1
                print(f"FAIL seed {seed}: {why}")
    print(f"vm_fixed_test: {a.seeds - failures} of {a.seeds} the same")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
