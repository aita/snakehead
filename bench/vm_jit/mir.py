# SPDX-License-Identifier: MIT
"""The VM by its interpreter, with today's JIT, and with MIR's JIT beside that (docs/design/mir-vm.md); CPython and PyPy to compare.

    python3.14 bench/vm_jit/mir.py --shvm SHVM --snakehead EXE [--runs 3] [--seconds 1] [--only NAME ...] [--sets NAME ...] --json FILE
    python3.14 bench/vm_jit/mir.py --show FILE

SHVM holds MIR's compiler (backend/vm/build.py), and is the same program for all three ways: the environment tells them apart. The sets:
`loops` (typed.py and anys.py here), `awfy` and `typed` (are-we-fast-yet without and with hints, bench/awfy) and `pyperformance`
(bench/pyperformance), whose files are fetched at pinned commits.

Two figures of a program, in milliseconds. **Best**: the fastest iteration of all. **All**: as many iterations as fill --seconds with
today's JIT, 5 at least, from the start of the process, with all that is compiled in it; the same number for each engine, and the fastest of
the runs. An iteration's time is the program's own; the start of the process and the reading of the image by the VM are not in it. Each output has to be CPython's.
"""

from __future__ import annotations

import argparse
import importlib.util
import json
import math
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path
from types import ModuleType

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
sys.path[:0] = [str(ROOT / "bench"), str(ROOT / "bench" / "awfy")]
import fetch  # noqa: E402
import originals  # noqa: E402

OUT = ROOT / "build" / "mir_vm"
WAYS = {"interpreter": {"SNAKEHEAD_VM_JIT": "off"}, "JIT": {}, "MIR": {"SNAKEHEAD_VM_MIR": "1000,stats"}}
ENGINES = [*WAYS, "CPython", "PyPy"]
STATS = re.compile(r"mir: (\d+) loops compiled, (\d+) refused, (\d+) dropped, \d+ learnt, \d+ guards, (\d+) bytes, (\d+) us, the first (\d+), reading images (\d+)")
LOOPS = {"typed": 3, "anys": 20}


def load(name: str) -> ModuleType:
    spec = importlib.util.spec_from_file_location(name + "_measure", ROOT / "bench" / name / "measure.py")
    assert spec is not None and spec.loader is not None
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


class Failed(Exception):
    pass


class Bench:
    def __init__(self, shvm: str, exe: str) -> None:
        self.shvm = shvm
        self.exe = exe
        originals.check("bench/vm_jit/")
        self.awfy, self.pyperformance = load("awfy"), load("pyperformance")

    def image(self, source: Path, name: str, *options: str) -> Path:
        out = OUT / name
        shutil.rmtree(out, ignore_errors=True)
        out.mkdir(parents=True)
        cmd = [self.exe, "build", str(source), *options, "--vm", "-X", f"runtime={ROOT / 'runtime'}", "-o", str(out / f"{source.stem}.shbc")]
        r = subprocess.run(cmd, capture_output=True, text=True, cwd=ROOT)
        if r.returncode != 0:
            lines = [x for x in (r.stdout + r.stderr).splitlines() if "error:" in x]
            raise Failed("it does not compile for the VM: " + (lines or ["?"])[0].replace(str(ROOT) + os.sep, "")[-200:])
        return out / f"{source.stem}.shbc"

    def prepare(self, kind: str, name: str) -> tuple[Path, Path, list[str]]:
        """What CPython runs, the image, and the arguments before the number of iterations."""
        if kind == "loops":
            return HERE / f"{name}.py", self.image(HERE / f"{name}.py", f"loops-{name}"), []
        if kind == "pyperformance":
            source = self.pyperformance.source(name)
            return source, self.image(source, f"pyperformance-{name}", "--mode=python"), []
        suite = self.awfy.Suite({})
        copy = suite.copy(name, kind == "typed", OUT / "source" / kind / name)
        return suite.at / "Python" / "harness.py", self.image(copy, f"{kind}-{name}", "--mode=python"), [name]

    def names(self, kind: str) -> list[str]:
        if kind == "loops":
            return list(LOOPS)
        if kind == "pyperformance":
            return list(self.pyperformance.PROGRAMS)
        if kind == "typed":
            import typed

            return [n for n in self.awfy.PROGRAMS if n in typed.programs()]
        return list(self.awfy.PROGRAMS)

    def run(self, kind: str, name: str, engine: str, where: tuple[Path, Path, list[str]], count: int) -> tuple[dict[str, list[float]], str, tuple[int, ...]]:
        """The times of each iteration, by the program's part; the rest of its output; what MIR's JIT says of itself."""
        source, image, args = where
        if engine in WAYS:
            command = [self.shvm, str(image)]
        else:
            command = [sys.executable if engine == "CPython" else fetch.pypy() or "", "-B", str(source)]
        if kind == "loops":
            more = [str(count)]
        elif kind == "pyperformance":
            more = ["--values", str(count)]
        else:
            more = [*args, str(count), str(self.awfy.PROGRAMS[name])]
        env = {**os.environ, **WAYS.get(engine, {})}
        try:
            r = subprocess.run([*command, *more], capture_output=True, text=True, env=env, timeout=240)
        except subprocess.TimeoutExpired:
            raise Failed("more than 240 s") from None
        if r.returncode != 0:
            raise Failed(f"exit {r.returncode}: " + ((r.stderr or r.stdout).strip().splitlines() or ["?"])[-1][:200])
        m = STATS.search(r.stderr)
        stats = tuple(int(x) for x in m.groups()) if m else ()
        if kind == "loops":
            return {p: [float(s) * 1e3] for p, s in re.findall(r"part (\w+): ([\d.]+) s", r.stderr)}, r.stdout, stats
        if kind == "pyperformance":
            found = self.pyperformance.LINE.findall(r.stdout)
            return {"": [float(s) * 1e3 for s, _ in found]}, "\n".join(x for _, x in found[:1]), stats
        return {"": [int(us) / 1e3 for us in self.awfy.RUNTIME.findall(r.stdout)]}, "", stats  # (the harness checks the result itself)


def measure(b: Bench, kind: str, name: str, runs: int, seconds: float) -> dict[str, object]:
    row: dict[str, object] = {"set": kind, "name": name}
    try:
        where = b.prepare(kind, name)
    except Failed as e:
        return {**row, "failed": {"VM": str(e)}}
    failed: dict[str, str] = {}
    engines = [e for e in ENGINES if e != "PyPy" or fetch.pypy()]
    count = LOOPS.get(name, 1)
    want = None
    if kind != "loops":
        try:
            first = b.run(kind, name, "JIT", where, 2)[0][""]
            count = min(60, max(5, int(seconds * 1000 / min(first))))
        except Failed as e:
            return {**row, "failed": {"JIT": str(e)}}
    best: dict[str, dict[str, float]] = {}
    whole: dict[str, dict[str, float]] = {}
    stats: tuple[int, ...] = ()
    for turn in range(runs):
        for e in engines:
            if e in failed or turn and e in ["interpreter", "CPython"] and kind != "loops":
                continue
            # (the slow ones need no warming up: a few iterations)
            n = count if kind == "loops" or e not in ["interpreter", "CPython"] else min(count, 3)
            try:
                times, output, said = b.run(kind, name, e, where, n)
            except Failed as problem:
                failed[e] = str(problem)
                continue
            if e == "MIR":
                stats = said
            if want is None:
                want = output
            elif output != want:
                failed[e] = "another output"
                continue
            for part, some in times.items():
                best.setdefault(part, {})[e] = min(best.get(part, {}).get(e, math.inf), *some)
                if n == count:
                    whole.setdefault(part, {})[e] = min(whole.get(part, {}).get(e, math.inf), sum(some))
    return {**row, "count": count, "best": best, "all": whole, "stats": stats, "failed": failed}


def show(rows: list[dict[str, object]], file: Path) -> None:
    for kind in dict.fromkeys(str(r["set"]) for r in rows):
        print(f"\n### {kind}\n")
        print("| | n | interpreter | JIT | MIR | CPython | PyPy | JIT / MIR, best | all: JIT | MIR | PyPy | JIT / MIR, all | loops taken, refused, dropped | compiling, ms |")
        print("|---" * 14 + "|")
        logs: list[float] = []
        logs_all: list[float] = []
        for r in rows:
            if r["set"] != kind:
                continue
            if "best" not in r:
                print(f"| {r['name']} | {r['failed']} |")
                continue
            stats = r["stats"]
            for part, best in r["best"].items():  # type: ignore[attr-defined]
                whole = r["all"].get(part, {})  # type: ignore[attr-defined]
                cell = lambda d, e: f"{d[e]:.1f}" if e in d else "–"  # noqa: E731
                a = best["JIT"] / best["MIR"] if "MIR" in best else 0
                c = whole["JIT"] / whole["MIR"] if "MIR" in whole else 0
                if a:
                    logs.append(math.log(a))
                    logs_all.append(math.log(c))
                more = f"{stats[0]}, {stats[1]}, {stats[2]} | {stats[4] / 1e3:.1f} + {stats[6] / 1e3:.1f}" if stats and part in ["", list(r["best"])[0]] else " | "  # type: ignore[index,call-overload]
                cells = [f"{r['name']} {part}".strip(), str(r["count"]), *(cell(best, e) for e in ENGINES), f"{a:.2f}", cell(whole, "JIT"), cell(whole, "MIR"), cell(whole, "PyPy"), f"{c:.2f}", more]
                print("| " + " | ".join(cells) + " |")
            for e, why in r["failed"].items():  # type: ignore[attr-defined]
                print(f"| {r['name']}, {e} | {why} |")
        if logs:
            print(f"\nJIT / MIR, geometric mean: best {math.exp(sum(logs) / len(logs)):.2f}, all {math.exp(sum(logs_all) / len(logs_all)):.2f}")
    print(f"\n{fetch.machine()}; {file.name}")


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--shvm")
    ap.add_argument("--snakehead")
    ap.add_argument("--runs", type=int, default=3)
    ap.add_argument("--seconds", type=float, default=1)
    ap.add_argument("--only", nargs="*")
    ap.add_argument("--sets", nargs="*", default=["loops", "awfy", "typed", "pyperformance"])
    ap.add_argument("--json", type=Path)
    ap.add_argument("--show", type=Path)
    a = ap.parse_args()
    if a.show:
        show(json.loads(a.show.read_text()), a.show)
        return
    b = Bench(str(Path(a.shvm).resolve()), str(Path(a.snakehead).resolve()))
    rows: list[dict[str, object]] = []
    for kind in a.sets:
        for name in b.names(kind):
            if not a.only or name in a.only:
                rows.append(measure(b, kind, name, a.runs, a.seconds))
                print(rows[-1], file=sys.stderr, flush=True)
                a.json.write_text(json.dumps(rows, indent=1) + "\n")
    show(rows, a.json)


if __name__ == "__main__":
    main()
