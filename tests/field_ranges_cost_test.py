# SPDX-License-Identifier: MIT
"""What the ranges of fields, parameters and results (Semantic.Field_ranges) cost the compiler on programs made to need many rounds: thousands of
constants beside a counter, fields that wait for each other in a chain, many methods, many branches. Each program's C++
is written within a limit far above what it takes (a tenth of a second or a few) and far below a round for each constant.

    python tests/field_ranges_cost_test.py [--limit 15]
"""
from __future__ import annotations

import argparse
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def program(fields: int, body: list[str]) -> str:
    start = [f"        self.f{i} = {i % 7}" for i in range(fields)]
    return "\n".join(["class C:", "    def __init__(self) -> None:", *start, "", "    def run(self, n: int) -> None:",
                      *(f"        {line}" for line in body), "", "", "c = C()", "c.run(3)", "print(c.f0, c.f1)", ""])


def programs() -> dict[str, str]:
    table = ", ".join(str((i * 2654435761 + 12345) % 2**32) for i in range(4096))
    waits = [f"self.f{i} = self.f{i - 1} + 1" for i in range(399, 0, -1)]
    methods = [f"\n    def m{i}(self) -> None:\n        self.f{i} = self.f{(i - 1) % 200} + 1" for i in range(200)]
    # each function calls the next two with more than it was given; the last calls the first
    ring = "\n".join(f"def f{i}(a: int, b: int = {i}) -> int:\n    if a == {i}:\n        return b\n    return f{(i + 1) % 600}(a + 1, b - a) + f{(i + 7) % 600}(a + {i % 5}, b=a)\n\n" for i in range(600))
    chain = "\n".join(f"def g{i}(a: int) -> int:\n    return g{i + 1}(a + 1) % {1000 + i}\n\n" for i in range(800)) + "\ndef g800(a: int) -> int:\n    return a\n\n"
    classes = "\n".join(f"class C{i}{f'(C{i - 1})' if i else ''}:\n" + "".join(
        f"    def m{j}(self, n: int, k: int) -> int:\n        return self.m{(j + 1) % 8}(n - 1, k + {i}) if n > 0 else k % {100 + i}\n\n" for j in range(8)) + "\n" for i in range(60))
    return {
        "600 functions that call each other with growing arguments": f"{ring}\nprint(f1(1) if len('ab') == 3 else 0)\n",
        "800 functions in a chain": f"{chain}\nprint(g0(1))\n",
        "60 classes that override 8 methods": f"{classes}\nprint(C5().m0(3, 1), C59().m1(2, 2))\n",
        "a table of 4096 constants beside a counter": program(2, ["self.f0 += 1", f"t = [{table}]", "self.f1 = t[n % len(t)] & 65535"]),
        "1600 remainders by other constants": program(2, ["self.f0 += 1", *(f"self.f1 = self.f0 % {1000 + 7 * i}" for i in range(1600))]),
        "a chain of 400 fields, the first a counter": program(400, [*waits, "self.f0 += 1"]),
        "a chain of 400 fields, the first masked": program(400, [*waits, "self.f0 = self.f0 & 7"]),
        "200 methods in a ring": program(200, ["self.f0 = 1"]).replace("\n\n\nc = C()", "\n" + "\n".join(methods) + "\n\n\nc = C()"),
        "600 sums with clamps": program(2, [line for i in range(600) for line in (f"if n > {i}:", f"    self.f0 += {i % 5}", "if self.f0 > 500:", "    self.f0 = 500", "self.f1 += self.f0")]),
    }


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--limit", type=float, default=15, help="seconds for each program")
    args = ap.parse_args()
    failed = 0
    with tempfile.TemporaryDirectory() as tmp:
        for name, text in programs().items():
            source = Path(tmp, "p.py")
            source.write_text(text, encoding="utf-8")
            begun = time.monotonic()
            try:
                r = subprocess.run([str(args.snakehead), "cpp", str(source), "-o", tmp], capture_output=True, text=True, timeout=args.limit, check=False)
                said = "ok" if r.returncode == 0 else f"FAIL: {r.stderr[-400:]}"
            except subprocess.TimeoutExpired:
                said = f"FAIL: more than {args.limit:g} s"
            failed += said != "ok"
            print(f"{time.monotonic() - begun:6.2f} s  {name}: {said}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
