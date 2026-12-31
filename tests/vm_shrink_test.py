# SPDX-License-Identifier: MIT
"""Images that tools/vm_shrink/shrink.py made smaller (an experiment: docs/design/bytecode-opt.md) against what they were:
the same output, traceback and exit status, interpreted and compiled.

    python tests/vm_shrink_test.py --shvm SHVM [IMAGE.shbc...] [--seeds 200] [--first 0]

The random programs have small functions without a handler, whose objects mostly stay in them: made in a loop, carried
to its next round, met by another where ways join, stored into under two names, one in another, in tuples.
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

ROOT = Path(__file__).resolve().parent.parent


CLASSES = """
class P:
    def __init__(self, n: int, x: float) -> None:
        self.n = n
        self.x = x

    def add(self, o: "P") -> "P":
        return P((self.n + o.n) % 1009, self.x * 0.5 + o.x)

    def pick(self, o: "P") -> "P":
        if self.n > o.n:
            return self
        return o

    def bump(self, k: int) -> None:
        self.n = self.n + k

    def both(self) -> int:
        return self.n * 3 + int(self.x > 1.0)


class Q:
    def __init__(self, a: P, b: P) -> None:
        self.a = a
        self.b = b
        self.k = 0

    def turned(self) -> "Q":
        return Q(self.b, self.a)


def split(a: int) -> tuple[int, int]:
    return a // 7, a % 7


held: list[P] = []
"""


def program(r: random.Random) -> str:
    out = [CLASSES]
    names = "pqst"

    def number() -> str:
        return r.choice(["i", "j", "k", "p.n", "q.n", "s.n", "p.both()", "(i * 5 + k) % 31", "k % 3", "(j - i) % 17", str(r.randrange(9)), "(i if k % 2 else j)", "(p.n if i > j else 3)"])

    def real() -> str:
        return r.choice(["x", "p.x", "q.x", "s.x * 0.5", "0.25", "k * 0.5", "x * 0.5 + 1.0"])

    def one(v: str, w: str, leak: bool) -> str:
        if r.random() < 0.15:   # (an argument by two ways: they meet right before the call)
            w = f"({w} if {number()} > 2 else {r.choice('pqs')})"
            return r.choice([f"{v} = {v}.add({w})", f"{v} = {v}.pick({w})", f"b = Q({v}, {w})", f"b = Q({w}, {w})"])
        kinds = [f"{v} = P({number()}, {real()})"] * 3 + [
            f"{v} = {v}.add(P({number()}, {real()}))", f"{v} = {v}.add({w})", f"{v} = {w}", f"{v}, {w} = {w}, {v}", f"{v} = {v}.pick({w})", f"{v}.n = {number()}", f"{v}.x = {real()}",
            f"{v}.bump({number()})", f"i = ({number()} + {number()}) % 1009", f"x = {real()} * 0.5 + {w}.x * 0.25", f"j = ({v}.n + {w}.n) % 1009", f"i, j = split({v}.n + j)",
            f"b = Q({v}, {w})", f"b = Q(P({number()}, 0.5), {w})", "b = b.turned()", f"{v} = b.a", "b.k += 1", "j = (j + b.k + b.b.n) % 1009", f"b.a.n = {number()}", f"u = ({number()}, {v}.x)", "i = u[0]",
            f"j += 1 if {v} is {w} else 0"]
        if leak:
            kinds += [f"held.append({v})", "held.append(b.a)"] * 2
        return r.choice(kinds)
    fs = 8
    for f in range(fs):
        leak = r.random() < 0.3
        use = r.sample(names[:3], r.randint(1, 3))
        out.append(f"def f{f}(i: int, j: int, x: float) -> str:")
        out += ["    k = 1", "    u = (0, 0.5)", *(f"    {v} = P({c}, {c}.5)" for c, v in enumerate(names[:3])), "    b = Q(p, q)"]

        def block(depth: int, left: int) -> None:
            for _ in range(r.randint(1, 3)):
                pad = "    " * depth
                kind = r.random()
                if kind < 0.62 or left == 0:
                    out.append(pad + one(r.choice(use), r.choice(use), leak))   # noqa: B023
                elif kind < 0.85:
                    out.append(pad + f"if {number()} {r.choice(['<', '==', '>='])} {number()}:")
                    block(depth + 1, left - 1)
                    if r.random() < 0.6:
                        out.append(pad + "else:")
                        block(depth + 1, left - 1)
                else:
                    c = f"c{len(out)}"
                    out.append(pad + f"for {c} in range({r.randint(1, 9)}):")
                    out.append(pad + f"    k = {c}")
                    block(depth + 1, left - 1)
        block(1, 1)
        out.append(f"    for c in range({r.choice([3, 12, 30])}):")
        out.append("        k = c")
        block(2, 2)
        fields = ", ".join(f"{v}.n, {v}.x" for v in use)
        out += [f"    return str((i, j, x, u[0], {fields}, b.k, b.a.n, b.b.x))", "", ""]
    out += ["def main() -> None:", "    for n in range(6):"]
    out += [f"        print('f{f}', f{f}(n * 3, n + 2, n * 0.75))" for f in range(fs)]
    out += ["    print(len(held), [(h.n, h.x) for h in held[-20:]], held[-1] is held[0] if held else None)", "", "", "main()"]
    return "\n".join(out) + "\n"


def compiled(seed: int, snakehead: Path, tmp: Path) -> Path:
    src = tmp / f"shrink_{seed}.py"
    src.write_text(program(random.Random(seed)))
    image = src.with_suffix(".shbc")
    made = subprocess.run([str(snakehead), "build", "--vm", str(src), "-o", str(image)], capture_output=True, text=True)
    if made.returncode != 0:
        raise SystemExit(f"seed {seed}: the program does not compile: {made.stderr[-500:]}")
    return image


def run(shvm: Path, image: Path, jit: str) -> tuple[int, bytes, bytes]:
    env = {k: v for k, v in os.environ.items() if not k.startswith("SNAKEHEAD_VM")} | {"SNAKEHEAD_VM_JIT": jit, "SNAKEHEAD_HASH_SEED": "0"}
    try:
        r = subprocess.run([str(shvm), str(image)], capture_output=True, env=env, timeout=10, stdin=subprocess.DEVNULL, cwd=image.parent)
    except subprocess.TimeoutExpired:
        return -99, b"", b""
    return r.returncode, r.stdout, r.stderr


def check(shvm: Path, image: Path, tmp: Path, how: list[str]) -> str:
    out = tmp / ("small_" + image.name)
    made = subprocess.run([sys.executable, str(ROOT / "tools" / "vm_shrink" / "shrink.py"), str(image), "-o", str(out), *how], capture_output=True, text=True)
    if made.returncode != 0:
        return "refused: " + (made.stderr.strip().splitlines() or ["?"])[-1]
    want = run(shvm, image, "off")
    if want[0] == -99:
        return "slow"
    for jit in ("off", "1", "20"):
        got = run(shvm, out, jit)
        if got != want:
            if run(shvm, image, "off") != want or run(shvm, image, jit) != want:
                return "differs from itself"
            pair = next(((x, y) for x, y in zip((want[1] + want[2]).splitlines(), (got[1] + got[2]).splitlines()) if x != y), None)
            return f"differs: JIT={jit}: status {got[0]} (want {want[0]}) {pair}"
    return "ok"


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--shvm", type=Path, required=True)
    ap.add_argument("--how", default="", help="more options for shrink.py")
    ap.add_argument("images", type=Path, nargs="*")
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--seeds", type=int, default=0)
    ap.add_argument("--first", type=int, default=0)
    ap.add_argument("--keep", type=Path)
    a = ap.parse_args()
    count: dict[str, int] = {}
    with tempfile.TemporaryDirectory() as t, concurrent.futures.ThreadPoolExecutor(os.cpu_count()) as pool:
        tmp = a.keep or Path(t)
        tmp.mkdir(parents=True, exist_ok=True)
        images = [*a.images, *pool.map(lambda s: compiled(s, a.snakehead, tmp), range(a.first, a.first + a.seeds))]
        for image, what in zip(images, pool.map(lambda i: check(a.shvm.resolve(), i.resolve(), tmp, a.how.split()), images)):
            count[what.split(":")[0]] = count.get(what.split(":")[0], 0) + 1
            if what not in ("ok", "slow"):
                print(f"{image.name}: {what}"[:300])
    print("vm_shrink_test:", ", ".join(f"{n} {k}" for k, n in sorted(count.items())))
    return 1 if count.get("differs") else 0


if __name__ == "__main__":
    sys.exit(main())
