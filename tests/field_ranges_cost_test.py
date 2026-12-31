# SPDX-License-Identifier: MIT
"""What the ranges of fields (Semantic.Field_ranges) cost the compiler on programs made to need many rounds: thousands of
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
    return {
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
                r = subprocess.run([str(args.snakehead), "emit", "cpp", str(source), "-o", tmp], capture_output=True, text=True, timeout=args.limit, check=False)
                said = "ok" if r.returncode == 0 else f"FAIL: {r.stderr[-400:]}"
            except subprocess.TimeoutExpired:
                said = f"FAIL: more than {args.limit:g} s"
            failed += said != "ok"
            print(f"{time.monotonic() - begun:6.2f} s  {name}: {said}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
