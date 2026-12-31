# SPDX-License-Identifier: MIT
"""What the generator covers of the language, against what tests/cases covers.

    python tests/fuzz/coverage.py [--seeds 0:100] [--jobs 4]

The programs' HIR (`snakehead emit hir`) gives the kinds of its nodes and the built-ins and runtime
functions they call. Those that the programs of tests/cases have and the random ones have not are
listed, the most used first, and how often the random programs have each of the others.
"""
from __future__ import annotations

import argparse
import json
import subprocess
import sys
import tempfile
from collections import Counter
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path
from typing import Any

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

import gen
from harness import ROOT, SNAKEHEAD, Result, accepted, seeds


def names(node: Any, found: Counter[str], where: str = "") -> None:
    if isinstance(node, dict):
        k = node.get("k")
        if isinstance(k, str):
            found[f"{where}.{k}"] += 1
            if "op" in node and isinstance(node["op"], str):
                found[f"{where}.{k} {node['op']}"] += 1
        for key, value in node.items():
            names(value, found, key if not isinstance(value, dict) or "k" in value else where)
    elif isinstance(node, list):
        for x in node:
            names(x, found, where)


def of_hir(folder: Path, file: Path) -> Counter[str]:
    out = folder / "p.json"
    r = subprocess.run([str(SNAKEHEAD), "emit", "hir", str(file), "-o", str(out)], capture_output=True, text=True)
    found: Counter[str] = Counter()
    if r.returncode == 0:
        doc = json.loads(out.read_text())
        for m in doc["modules"]:
            m.pop("source", None)
        for table in ("builtins", "functions", "methods", "types", "classes"):
            names(doc[table], found, table)
        for b in doc["builtins"]:
            found["builtin " + json.dumps({k: v for k, v in b.items() if k in ("k", "op", "call", "name", "cpp")})] += 1
    return found


def of_seed(seed: int) -> Counter[str]:
    with tempfile.TemporaryDirectory() as tmp:
        text = accepted(gen.program(seed), Path(tmp), ["emit", "cpp", "p.py", "-o", "cpp"], Result(), "check")
        if text is None:
            return Counter()
        (Path(tmp) / "p.py").write_text(text)
        return of_hir(Path(tmp), Path(tmp) / "p.py")


def of_case(file: str) -> Counter[str]:
    with tempfile.TemporaryDirectory() as tmp:
        return of_hir(Path(tmp), Path(file))


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--seeds", default="0:100")
    ap.add_argument("--jobs", type=int, default=4)
    opts = ap.parse_args()
    with ProcessPoolExecutor(opts.jobs) as pool:
        cases: Counter[str] = Counter()
        for c in pool.map(of_case, [str(p) for p in sorted((ROOT / "tests" / "cases").glob("*.py"))]):
            cases.update(c)
        mine: Counter[str] = Counter()
        for c in pool.map(of_seed, seeds(opts.seeds)):
            mine.update(c)
    missing = [n for n, _ in cases.most_common() if n not in mine]
    print(f"{len(cases)} kinds in tests/cases, {len(cases) - len(missing)} of them in the random programs; not there:")
    for n in missing:
        print(f"{cases[n]:6} {n}")
    print("the least used of the others:")
    for n, count in sorted(((n, mine[n]) for n in cases if n in mine), key=lambda x: x[1])[:40]:
        print(f"{count:6} {n}")


if __name__ == "__main__":
    main()
