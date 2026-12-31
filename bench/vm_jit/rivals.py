# SPDX-License-Identifier: MIT
"""are-we-fast-yet by MIR's JIT, PyPy and LuaJIT, each in its own language's version (docs/design/mir-bench.md, section 5).

    python3.14 bench/vm_jit/rivals.py --shvm SHVM --snakehead EXE [--runs 3] [--seconds 1] [--only NAME ...]

By turns, each run filling --seconds; the fastest iteration of all, and the median of the runs' second halves, in milliseconds. "hints": the
Python version with types, for which PyPy runs the one without. The harness checks each result."""

from __future__ import annotations

import argparse
import math
import os
import statistics
import subprocess
from pathlib import Path

import mir

WAYS = ["JIT", "MIR", "MIR, hints", "PyPy", "LuaJIT"]


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--shvm", required=True)
    ap.add_argument("--snakehead", required=True)
    ap.add_argument("--runs", type=int, default=3)
    ap.add_argument("--seconds", type=float, default=1)
    ap.add_argument("--only", nargs="*")
    a = ap.parse_args()
    b = mir.Bench(str(Path(a.shvm).resolve()), str(Path(a.snakehead).resolve()))
    typed = b.names("typed")
    logs: dict[tuple[str, str], list[float]] = {}
    print("| | " + " | ".join(WAYS) + " | PyPy / MIR | LuaJIT / MIR | with hints | |")
    print("|---" * (len(WAYS) + 5) + "|", flush=True)
    for name, inner in b.awfy.PROGRAMS.items():
        if a.only and name not in a.only:
            continue
        source, image, _ = b.prepare("awfy", name)
        lua = source.parent.parent / "Lua"
        on = {**os.environ, **mir.WAYS["MIR"]}
        ways = {"JIT": ([b.shvm, str(image)], source.parent, dict(os.environ)), "MIR": ([b.shvm, str(image)], source.parent, on)}
        if name in typed:
            ways["MIR, hints"] = ([b.shvm, str(b.prepare("typed", name)[1])], source.parent, on)
        ways["PyPy"] = ([mir.fetch.pypy() or "pypy3", "-B", str(source)], source.parent, dict(os.environ))
        ways["LuaJIT"] = (["luajit", "harness.lua"], lua, dict(os.environ))

        def run(way: str, n: int) -> list[float]:
            command, cwd, env = ways[way]
            r = subprocess.run([*command, name if way != "LuaJIT" else name.lower(), str(n), str(inner)], capture_output=True, text=True, env=env, cwd=cwd, timeout=300)
            if r.returncode != 0:
                raise SystemExit(f"{name}, {way}: {(r.stderr or r.stdout)[-300:]}")
            return [int(us) / 1e3 for us in b.awfy.RUNTIME.findall(r.stdout)]

        best: dict[str, float] = {}
        late: dict[str, list[float]] = {w: [] for w in ways}
        count = {w: max(6, min(400, int(a.seconds * 1000 / max(0.1, min(run(w, 4)))))) for w in ways}
        for _ in range(a.runs):
            for w in ways:
                t = run(w, count[w])
                best[w] = min(best.get(w, math.inf), *t)
                late[w] += t[len(t) // 2 :]
        cells = [f"{best[w]:.1f} ({statistics.median(late[w]):.1f})" if w in best else "–" for w in WAYS]
        for m in ["MIR", "MIR, hints"]:
            for w in ["PyPy", "LuaJIT"]:
                if m in best:
                    x = best[w] / best[m]
                    logs.setdefault((m, w), []).append(math.log(x))
                    cells.append(f"{x:.2f}")
                else:
                    cells.append("–")
        print(f"| {name} | " + " | ".join(cells) + " |", flush=True)
    for (m, w), some in logs.items():
        print(f"{w} / {m}, geometric mean of {len(some)}: {math.exp(sum(some) / len(some)):.2f}")


if __name__ == "__main__":
    main()
