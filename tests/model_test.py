# SPDX-License-Identifier: MIT
"""Random operations on the built-in types, against CPython (tests/model).

    python tests/model_test.py [NAME ...] [--seed S] [--count N] [--steps K] [-j J] [--cc clang|gcc]
                               [--release] [--sanitize] [--stress] [--vm [--shvm EXE]]

Each program of tests/model makes a sequence of random operations on a few values and prints
each one's result: it takes a seed and a number of steps, so it is built once and run with many
seeds, by CPython and by Snakehead, and what it prints must be the same, exceptions included.
A step draws its numbers from the seed and its own number only (tests/model/rng.py): where a
seed differs, the test drops steps while it still differs and prints the few that are left, with
the command that runs them.

--seed is the first seed, --count how many;
--sanitize builds with AddressSanitizer and UBSan (with collection at every safe point and
freed cells poisoned under --stress); --vm runs the programs on the register VM.
"""
from __future__ import annotations

import argparse
import os
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from oracle import require_oracle

ROOT = Path(__file__).resolve().parent.parent
MODEL = ROOT / "tests" / "model"
BUILD = ROOT / "build" / "model"
SANITIZE = "-fsanitize=address,undefined -fno-sanitize-recover=undefined"
STRESS = "-DSNAKEHEAD_GC_STRESS -ftrivial-auto-var-init=pattern -DSNAKEHEAD_GC_POISON=1"
TIMEOUT = 300


def programs() -> list[str]:
    return sorted(p.stem for p in MODEL.glob("*.py") if p.stem != "rng")


def run(cmd: list[str], args: list[str], env: dict[str, str]) -> tuple[int, list[str], str]:
    try:
        r = subprocess.run([*cmd, *args], capture_output=True, env=env, timeout=TIMEOUT, check=False)
    except subprocess.TimeoutExpired:
        return -999, [], "timed out"
    return r.returncode, r.stdout.decode("utf-8", "replace").splitlines(), r.stderr.decode("utf-8", "replace")


class Program:
    def __init__(self, name: str, command: list[str], env: dict[str, str]) -> None:
        self.name = name
        self.command = command
        self.env = env

    def differs(self, args: list[str]) -> str | None:
        """What the two print that is not the same (the first such line), or None."""
        want_code, want, want_err = run([sys.executable, str(MODEL / f"{self.name}.py")], args, {**os.environ, "PYTHONHASHSEED": "0", "PYTHONPATH": str(ROOT / "cpython-compat")})
        code, got, err = run(self.command, args, self.env)
        for a, b in zip(want, got):
            if a != b:
                at = next((i for i, (x, y) in enumerate(zip(a, b)) if x != y), min(len(a), len(b)))
                at = max(0, at - 60)
                head = a.split(" ", 2)[:2]
                return f"step {' '.join(head)}\n    CPython   ...{a[at:at + 300]}\n    Snakehead ...{b[at:at + 300]}"
        if len(want) != len(got) or code != want_code:
            where = want[len(got)][:300] if len(got) < len(want) else "(the end)"
            return (f"exit status {code}, CPython's {want_code}; {len(got)} lines, CPython's {len(want)}\n"
                    f"    CPython goes on with {where}\n    stderr: {(err or want_err)[-1500:]}")
        return None

    def reduce(self, seed: int, count: int) -> tuple[list[int], str]:
        """The steps left of 0..count-1 when none can be dropped (delta debugging)."""
        steps = list(range(count))

        def fails(some: list[int]) -> str | None:
            return self.differs([str(seed), "-", *map(str, some)])

        why = fails(steps)
        if why is None:
            return steps, "the difference went away when the steps were listed"
        size = len(steps) // 2
        while size >= 1:
            at = 0
            while at < len(steps):
                rest = steps[:at] + steps[at + size:]
                w = fails(rest) if rest else None
                if w is not None:
                    steps, why = rest, w
                else:
                    at += size
            size //= 2
        return steps, why


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("names", nargs="*", help="programs of tests/model (default: all)")
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--count", type=int, default=20)
    ap.add_argument("--steps", type=int, default=1000)
    ap.add_argument("-j", "--jobs", type=int, default=os.cpu_count() or 1)
    ap.add_argument("--cc", default="clang")
    ap.add_argument("--release", action="store_true")
    ap.add_argument("--sanitize", action="store_true")
    ap.add_argument("--stress", action="store_true")
    ap.add_argument("--vm", action="store_true")
    ap.add_argument("--shvm", type=Path)
    ap.add_argument("--no-reduce", action="store_true")
    args = ap.parse_args()
    require_oracle("model_test")

    flags = " ".join(f for f in (os.environ.get("SNAKEHEAD_CLANG_FLAGS", ""), SANITIZE if args.sanitize else "",
                                 STRESS if args.stress else "") if f)
    env = {**os.environ, "SNAKEHEAD_CLANG_FLAGS": flags, "SNAKEHEAD_HASH_SEED": "0", "ASAN_OPTIONS": "detect_leaks=0"}
    if args.stress:
        env["SNAKEHEAD_SHADOW_STACK"] = "live"
    kind = "-".join([args.cc.split("=")[0], *(k for k in ("release", "sanitize", "stress", "vm") if getattr(args, k))])
    shvm = args.shvm
    if args.vm and shvm is None:
        r = subprocess.run([sys.executable, str(ROOT / "runtime" / "vm" / "build.py")], capture_output=True, text=True, check=False)
        if r.returncode != 0:
            print(r.stderr)
            return 1
        shvm = Path(r.stdout.split()[-1])

    def build(name: str) -> Program | None:
        source = str(MODEL / f"{name}.py")
        out = BUILD / kind / name
        out.mkdir(parents=True, exist_ok=True)
        if args.vm:
            image = out / f"{name}.shbc"
            cmd = [str(args.snakehead), "build", "--vm", source, "-o", str(image)]
        else:
            cmd = [str(args.snakehead), "build", source, "--cc", args.cc, "--build-dir", str(out), '--config=lints.cpython-may-diff="off"',
                   *(["--release"] if args.release else [])]
        r = subprocess.run(cmd, capture_output=True, text=True, env=env, check=False)
        if r.returncode != 0:
            print(f"FAIL {name}: not built\n{r.stdout}{r.stderr}")
            return None
        if args.vm:
            return Program(name, [str(shvm), str(image)], env)
        exes = [p for p in out.glob(f"*/{name}.exe")]
        return Program(name, [str(max(exes, key=lambda p: p.stat().st_mtime))], env)

    names = args.names or programs()
    failed = 0
    built = [build(n) for n in names]
    failed += built.count(None)
    work = [(p, s) for p in built if p is not None for s in range(args.seed, args.seed + args.count)]
    reduced: dict[str, int] = {}
    with ThreadPoolExecutor(args.jobs) as pool:
        for (p, seed), why in zip(work, pool.map(lambda w: w[0].differs([str(w[1]), str(args.steps)]), work)):
            if why is None:
                continue
            failed += 1
            print(f"FAIL {p.name} seed {seed}: {why}", flush=True)
            if args.no_reduce or reduced.get(p.name, 0) >= 3:
                continue
            reduced[p.name] = reduced.get(p.name, 0) + 1
            steps, last = p.reduce(seed, args.steps)
            print(f"  reduced: {last}\n  {' '.join(p.command)} {seed} - {' '.join(map(str, steps))}", flush=True)
    print(f"{failed} failed" if failed else f"All equal: {len(names)} programs, {args.count} seeds from {args.seed}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
