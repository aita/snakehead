# SPDX-License-Identifier: MIT
"""The memory a program takes while it makes garbage (docs/memory.md, "Safe points"): a loop, or a
recursion, that makes a value of about 1 MB a step and drops it must collect at its safe points, however
the value is made: an operator, a call, an int's arithmetic. Peak resident memory, each way in a process
of its own.

    python tests/memory_test.py [--snakehead PATH] [--cc clang]

Without a safe point a step, 600 steps take 600 MB. Linux (ru_maxrss).
"""
from __future__ import annotations

import argparse
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LIMIT_MB = 64
# 200 deep, what a mark spread over several steps has not freed yet (a safe point a level; 620 without)
LIMITS = {"recursion": 320}

# name -> (definitions, the statements of a step: i the step, t the total)
WAYS = {
    "list_repeat": ("", "xs = [i] * 131072\nt += len(xs)"),
    "list_display": ("", "xs = [i for _ in range(131072)]\nt += len(xs)"),
    "list_append": ("", "xs = [i]\nfor _ in range(131072):\n    xs.append(i)\nt += len(xs)"),
    "in_a_function": ("def big(i: int) -> list[int]:\n    return [i] * 131072\n", "t += len(big(i))"),
    "in_an_init": ("class Box:\n    def __init__(self, i: int) -> None:\n        self.xs = [i] * 131072\n", "t += len(Box(i).xs)"),
    "in_a_branch": ("", "if i % 2 == 0:\n    xs = [i] * 262144\n    t += len(xs)"),
    "str_operator": ("", "s = TEXT + tail\nt += len(s)"),
    "str_of": ("", "s = TEXT + str(i)\nt += len(s)"),
    "operator_no_call": ("", "xs = [i] * 131072\nt += xs[0] % 2"),
    "list_in_place": ("", "xs = [i]\nxs *= 131072\nt += xs[0] % 2"),
    "value_operator": ("@dataclass(frozen=True)\nclass Vec:\n    xs: list[int]\n\n    def __add__(self, o: Vec) -> Vec:\n"
                       "        return Vec([self.xs[0] + o.xs[0]] * 131072)\n", "v = v + w\nt = v.xs[0]"),
    "big_int": ("", "x = huge + i\nt += tiny(x & 7)"),
    # (int operators on a field: no call at all in the C++)
    "field_in_place": ("class Cell:\n    def __init__(self, v: int) -> None:\n        self.v = v\n", "c.v += 1\nt += 1"),
    "field_counted_and_tested": ("", "c.v -= 1\nif c.v <= 0:\n    t += 1"),
    "field_stored": ("", "c.v = huge - i\nt += 1"),
    "field_negated": ("", "c.v = -c.v\nt += 1"),
    "field_inverted": ("", "c.v = ~c.v\nt += 1"),
    "compared_only": ("", "if huge + i > c.v:\n    t += 1"),
    "tested_in_a_branch": ("", "c.v -= 1\nif c.v <= 0:\n    t += 1\nelif i % 2 == 0:\n    xs = [i] * 131072\n    t += len(xs)"),
    "big_int_function": ("def plus(a: int, b: int) -> int:\n    return a + b\n", "t += plus(huge, i) & 7"),
    # (what it makes on the way down is garbage at once)
    "recursion": ("def plus_one(a: int) -> int:\n    return a + 1\n\n\ndef down(n: int, a: int) -> int:\n    if n == 0:\n        return 0\n    c = plus_one(a) & 7\n    return down(n - 1, a) + c\n",
                  "if i % 200 == 0:\n    t += down(200, huge)"),
}


def program() -> str:
    out = ["from __future__ import annotations", "", "import sys", "from dataclasses import dataclass", "from typing import Final", "", 'TEXT: Final = "0123456789abcdef"', "", "", "def tiny(n: int) -> int:", "    return n % 7", "", ""]
    for name, (defs, step) in WAYS.items():
        out += [*defs.splitlines(), "", "", f"def way_{name}(n: int, tail: str, huge: int) -> int:", "    t = 0", *(["    v = Vec([1])", "    w = Vec([1])"] if name == "value_operator" else []), *(["    c = Cell(huge)"] if "c.v" in step else []), "    for i in range(n):"]
        out += ["        " + line for line in step.splitlines()] + ["    return t", "", ""]
    out += ["def main() -> None:", '    tail = "y" * 1000000', "    huge = 1 << 8000000", "    way = sys.argv[1]"]
    for name in WAYS:
        out += [f'    if way == "{name}":', f"        print(way_{name}(600, tail, huge))"]
    return "\n".join([*out, "", "", 'if __name__ == "__main__":', "    main()", ""])


def peak_mb(cmd: list[str]) -> tuple[str, int]:
    """The output, and the peak resident memory (a small Python's only child's)."""
    wrap = ("import resource, subprocess, sys; r = subprocess.run(sys.argv[1:], capture_output=True, text=True); "
            "print(r.stdout.strip() if r.returncode == 0 else f'exit status {r.returncode}', resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss)")
    out, kb = subprocess.run([sys.executable, "-c", wrap, *cmd], capture_output=True, text=True, check=True).stdout.rsplit(maxsplit=1)
    return out, int(kb) // 1024


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "bin" / "main.exe")
    ap.add_argument("--cc", default="clang")
    args = ap.parse_args()
    bad = 0
    with tempfile.TemporaryDirectory() as tmp:
        src = Path(tmp) / "ways.py"
        src.write_text(program(), encoding="utf-8")
        r = subprocess.run([str(args.snakehead), "build", str(src), "--cc", args.cc, "--release", "--no-debug", "--runtime", str(ROOT / "runtime"),
                            "-o", str(Path(tmp) / "out")], capture_output=True, text=True, cwd=ROOT)
        if r.returncode:
            print((r.stdout + r.stderr)[-3000:])
            return 1
        exe = next((Path(tmp) / "out").glob("*/ways.exe"))
        for name in WAYS:
            want = subprocess.run([sys.executable, str(src), name], capture_output=True, text=True, check=True).stdout.strip()
            got, mb = peak_mb([str(exe), name])
            limit = LIMITS.get(name, LIMIT_MB)
            if got != want or mb > limit:
                bad += 1
                print(f"FAIL {name}: {mb} MB at the peak (at most {limit}), {got!r}, CPython {want!r}")
    print(f"{len(WAYS) - bad} of {len(WAYS)} ways to make garbage stay under their limits")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
