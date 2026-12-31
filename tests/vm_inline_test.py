# SPDX-License-Identifier: MIT
"""Programs compiled with small functions put in the place of their calls (docs/design/bytecode-opt.md, 7) against
the same compiled with SNAKEHEAD_VM_INLINE=0: output, traceback and exit status, interpreted and compiled.

    python tests/vm_inline_test.py [--shvm SHVM] [PROGRAM.py...] [--seeds 200] [--first 0]

shvm is built first (runtime/vm/build.py) unless --shvm names one.
"""
from __future__ import annotations

import argparse
import concurrent.futures
import os
import random
import re
import subprocess
import sys
import tempfile
from pathlib import Path

import vm_shrink_test

ROOT = Path(__file__).resolve().parent.parent

# functions that raise, one in another, with a handler here and there: the traceback names each
RAISING = """import traceback


class Box:
    def __init__(self, items: list[int]) -> None:
        self.items = items

    def at(self, i: int) -> int:
        return self.items[i]

    def div(self, i: int, d: int) -> int:
        return self.at(i) // d


def half(n: int) -> int:
    if n % 5 == 4:
        raise ValueError("odd " + str(n))
    return n // 2


def both(b: Box, i: int, d: int) -> int:
    v = b.div(i, d)
    return half(v) + half(i)


def chosen(b: Box, i: int) -> int:
    return both(b, i, 1) if i % 2 == 0 else b.at(
        i + 1)


"""


def raising(r: random.Random) -> str:
    out = [RAISING]
    for f in range(6):
        out.append(f"def g{f}(b: Box, n: int) -> int:")
        out.append("    t = 0")
        for _ in range(r.randint(1, 4)):
            call = r.choice(["b.at({i})", "b.div({i}, {j})", "half({i} + t % 3)", "both(b, {i}, {j})", "chosen(b, {i})"] + [f"g{k}(b, {{i}})" for k in range(f)])
            call = call.format(i=r.choice(["n", "n + 1", "n % 4", "3", "n * 2"]), j=r.choice(["n", "n - 2", "1", "n % 3"]))
            kind = r.randrange(4)
            if kind == 0:
                out += ["    try:", f"        t += {call}", f"    except {r.choice(['ValueError', 'IndexError', 'ZeroDivisionError'])}:", "        t += 100"]
            elif kind == 1:
                out += [f"    for k in range({r.randint(1, 3)}):", f"        t += {call} + k"]
            else:
                out.append(f"    t += {call}")
        out += ["    return t", "", ""]
    out += ["def main() -> None:", "    b = Box([k * 7 % 23 for k in range(9)])", "    for n in range(12):"]
    for f in range(6):
        out += ["        try:", f"            print('g{f}', n, g{f}(b, n))", "        except Exception:", "            print(traceback.format_exc())"]
    out += [f"    print(g{r.randrange(6)}(b, {r.choice([4, 9, 30])}))", "", "", "main()"]
    return "\n".join(out) + "\n"


def program(seed: int) -> str:
    r = random.Random(seed)
    return raising(r) if seed % 2 else vm_shrink_test.program(r)


def check(src: Path, snakehead: Path, shvm: Path, tmp: Path) -> str:
    images = []
    for how in ("0", ""):
        out = tmp / (re.sub(r"\W", "_", str(src))[-80:] + how + ".shbc")
        env = {k: v for k, v in os.environ.items() if k != "SNAKEHEAD_VM_INLINE"} | ({"SNAKEHEAD_VM_INLINE": how} if how else {})
        made = subprocess.run([str(snakehead), "build", "--vm", str(src), "-o", str(out)], capture_output=True, text=True, env=env, cwd=ROOT)
        if made.returncode != 0:
            return "refused" if how else "differs: does not compile: " + made.stderr[-200:]
        images.append(out)
    same = images[0].read_bytes() == images[1].read_bytes()
    want = vm_shrink_test.run(shvm, images[0], "off")
    if want[0] == -99:
        return "slow"
    for jit in ("off", "1", "20"):
        got = vm_shrink_test.run(shvm, images[1], jit)
        if got != want:
            if vm_shrink_test.run(shvm, images[0], "off") != want or vm_shrink_test.run(shvm, images[0], jit) != want:
                return "differs from itself"
            a, b = (want[1] + want[2]).splitlines(), (got[1] + got[2]).splitlines()
            return f"differs: JIT={jit}: status {got[0]} (want {want[0]}) {next(((x, y) for x, y in zip(a, b) if x != y), (len(a), len(b)))}"
    return "ok, nothing taken in" if same else "ok"


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--shvm", type=Path, help="(default: built as vm_test.py's, which has the JIT where there is a clang)")
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--seeds", type=int, default=0)
    ap.add_argument("--first", type=int, default=0)
    ap.add_argument("--keep", type=Path)
    ap.add_argument("programs", type=Path, nargs="*")
    a = ap.parse_args()
    if a.shvm is None:
        built = subprocess.run([sys.executable, str(ROOT / "runtime" / "vm" / "build.py")], capture_output=True, text=True)
        a.shvm = Path((built.stdout.strip().splitlines() or ["?"])[-1])
        if built.returncode != 0:
            print(built.stdout + built.stderr + "FAIL: shvm does not build")
            return 1
    count: dict[str, int] = {}
    with tempfile.TemporaryDirectory() as t, concurrent.futures.ThreadPoolExecutor(os.cpu_count()) as pool:
        tmp = (a.keep or Path(t)).resolve()
        tmp.mkdir(parents=True, exist_ok=True)
        sources = [p.resolve() for p in a.programs]
        for seed in range(a.first, a.first + a.seeds):
            sources.append(tmp / f"inline_{seed}.py")
            sources[-1].write_text(program(seed))
        for src, what in zip(sources, pool.map(lambda s: check(s, a.snakehead, a.shvm.resolve(), tmp), sources)):
            count[what.split(":")[0]] = count.get(what.split(":")[0], 0) + 1
            if what.startswith("differs:"):
                print(f"{src.name}: {what}"[:300])
    print("vm_inline_test:", "; ".join(f"{n} {k}" for k, n in sorted(count.items())))
    return 1 if count.get("differs") else 0


if __name__ == "__main__":
    sys.exit(main())
