# SPDX-License-Identifier: MIT
"""The secret of the hashes of strs and bytes (docs/design/core-tables.md, "The hashes, and their secret"): a program compiled to
C++ and the register VM under SNAKEHEAD_HASH_SEED, against CPython under PYTHONHASHSEED.

    python tests/hash_seed_test.py [--cc clang|gcc|msvc] [--snakehead PATH] [--no-vm]

- Without the variable (and with it empty, or "random") two processes print different hashes, and so do two child processes.
- With a seed they print CPython's, sets of strs in CPython's order too; a child process takes its parent's variable.
- A bad value ends the program at its first hash of a str, with CPython's words and status, and not before it.
- Hashes of numbers, None and tuples of them are the same under every seed.
- Threads that hash first at the same moment agree.
- `--hash-seed N` and hash-seed in [build] make the seed a constant, and the variable is not read.

On Windows without the child processes, which Snakehead does not start there yet.
"""
from __future__ import annotations

import argparse
import os
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
VARIABLE = "SNAKEHEAD_HASH_SEED"

SHOWN = """\
def main() -> None:
    print("started")
    print(hash(12), hash(0.25), hash((1, 2.5, (3, True))), {9, 1, 40})
    print(hash("a"), hash("a longer text than sixteen"), hash("é"), hash("漢字"), hash("😀"), hash(b"abc"), hash(("a", 1)), hash(frozenset(["a", "b"])))
    print({"one", "two", "three", "four", "five", "six"}, {b"x", b"yy", b"zzz"}, {("a", 1), ("b", 2), ("c", 3)}, {"k": 1, "j": 2})


main()
"""
NO_HASH = """\
print("no str is hashed", {1: 2}, {3, 4})
"""
THREADS = """\
import threading

go = threading.Event()
found: list[int] = [0] * 8


def work(i: int) -> None:
    go.wait()
    found[i] = hash("the first of all")


threads = [threading.Thread(target=work, args=(i,)) for i in range(8)]
for t in threads:
    t.start()
go.set()
for t in threads:
    t.join()
print(len({n for n in found}), found[0] == hash("the first " + "of all"), found[0] != 0)
"""
CHILDREN = """\
import subprocess
import sys

print(hash("a child's"), flush=True)
for own in sys.argv[1:]:   # (its own path, twice; none for a child)
    subprocess.run([own])
"""
BAD = ["x", "-1", "4294967296", "1 ", "0x10", " ", "99999999999999999999999", "Random"]
SEEDS = ["0", "1", "42", "4294967295", " 7", "+5", "007"]


def run(cmd: list[str], seed: str | None, name: str = VARIABLE) -> subprocess.CompletedProcess[str]:
    env = {k: v for k, v in os.environ.items() if k not in (VARIABLE, "PYTHONHASHSEED")}
    env["PYTHONUTF8"] = "1"
    if seed is not None:
        env[name] = seed
    return subprocess.run(cmd, env=env, capture_output=True, text=True, encoding="utf-8", timeout=600)   # (the first may build the VM)


def check_program(shown: list[str], no_hash: list[str], source: Path) -> list[str]:
    """One way to run the two programs, against CPython."""
    fails = []
    for seed in (None, "", "random"):
        a, b = run(shown, seed).stdout.splitlines(), run(shown, seed).stdout.splitlines()
        if len(a) != 4 or a[:2] != b[:2] or a[2] == b[2]:
            fails.append(f"{seed!r}: two runs give {a} and {b}")
    fixed = run([sys.executable, str(source)], None).stdout.splitlines()[1]
    for seed in SEEDS:
        want, got = run([sys.executable, str(source)], seed, "PYTHONHASHSEED"), run(shown, seed)
        if (got.stdout, got.returncode) != (want.stdout, want.returncode) or want.stdout.splitlines()[1] != fixed:
            fails.append(f"{seed!r}: {got.stdout}{got.stderr}\nCPython: {want.stdout}{want.stderr}")
    for seed in BAD:
        want, got = run([sys.executable, str(source)], seed, "PYTHONHASHSEED"), run(shown, seed)
        # (CPython reads it as it starts, a program at its first hash; `run` writes the compiler's warnings before)
        words = 'must be "random" or an integer in range [0; 4294967295]'
        # (its unsigned long has 32 bits on Windows, where it takes -1 for 4294967295)
        if (sys.platform != "win32" or seed != "-1") and (want.returncode != 1 or "PYTHONHASHSEED " + words not in want.stderr):
            fails.append(f"{seed!r}: CPython itself says {want.returncode}, {want.stderr}")
        if got.returncode != 1 or (got.stderr.splitlines() or [""])[-1] != f"Fatal error: {VARIABLE} {words}" or got.stdout.splitlines() != ["started", fixed]:
            fails.append(f"{seed!r}: exit status {got.returncode}, {got.stdout!r}, {got.stderr!r}")
        r = run(no_hash, seed)
        if (r.returncode, r.stdout, r.stderr) != (0, "no str is hashed {1: 2} {3, 4}\n", ""):
            fails.append(f"{seed!r}, no hash: exit status {r.returncode}, {r.stdout!r}, {r.stderr!r}")
    return fails


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--cc", default="clang")
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--no-vm", action="store_true")
    args = ap.parse_args()
    snakehead = str(args.snakehead.resolve())
    fails: list[str] = []
    with tempfile.TemporaryDirectory() as t:
        tmp = Path(t)
        for name, text in {"shown": SHOWN, "no_hash": NO_HASH, "threads": THREADS, "children": CHILDREN, "project": SHOWN}.items():
            (tmp / name).mkdir()
            (tmp / name / f"{name}.py").write_text(text, encoding="utf-8")
        (tmp / "project" / "snakehead.toml").write_text('[build]\nhash-seed = 42\n', encoding="utf-8")

        def built(name: str, *options: str) -> list[str]:
            out = tmp / name / ("out" + "".join(options))
            r = subprocess.run([snakehead, "build", str(tmp / name / f"{name}.py"), "--cc", args.cc, "--build-dir", str(out), *options], capture_output=True, text=True, encoding="utf-8")
            if r.returncode != 0:
                raise SystemExit(f"{name} {options}: does not build\n{r.stderr}")
            return [r.stdout.strip().splitlines()[-1]]

        shown = built("shown")   # (the runtime first, which the cache keeps for the others)
        starts_children = sys.platform != "win32"
        jobs = [("no_hash",), ("threads",), ("shown", "--config=build.hash-seed=1"), ("project",), ("project", "--config=build.hash-seed=0"), *([("children",)] if starts_children else [])]
        with ThreadPoolExecutor(3) as pool:
            no_hash, threads, one, project, zero, *children = pool.map(lambda j: built(*j), jobs)
        source = tmp / "shown" / "shown.py"
        fails += [f"compiled, {f}" for f in check_program(shown, no_hash, source)]
        if not args.no_vm:
            vm = [[snakehead, "run", str(tmp / name / f"{name}.py"), "--build-dir", str(tmp / name / "vm")] for name in ("shown", "no_hash")]
            fails += [f"VM, {f}" for f in check_program(*vm, source)]
        # the seed as a constant: the variable, a bad one too, says nothing
        for exe, seed in ((one, "1"), (project, "42"), (zero, "0")):
            want = run([sys.executable, str(source)], seed, "PYTHONHASHSEED").stdout
            fails += [f"--hash-seed {seed}, {VARIABLE}={v!r}: {r.stdout}{r.stderr}" for v in (None, "7", "x") if (r := run(exe, v)).stdout != want or r.returncode != 0]
        for bad in ("random", "-1", "4294967296", ""):
            r = subprocess.run([snakehead, "build", str(source), f"--config=build.hash-seed={bad}"], capture_output=True, text=True, cwd=tmp)
            if r.returncode != 2 or "--hash-seed takes a number, 0 to 4294967295" not in r.stderr:
                fails.append(f"--config=build.hash-seed={bad}: exit status {r.returncode}, {r.stderr}")
        fails += [f"threads: {r.stdout!r} {r.stderr}" for _ in range(20) if (r := run(threads, None)).stdout != "1 True True\n"]
        for exe in children:
            r = run(exe * 3, None)
            if len(set(r.stdout.splitlines())) != 3:
                fails.append(f"children without a seed: {r.stdout!r} {r.stderr}")
            r = run(exe * 3, "3")
            if len(r.stdout.splitlines()) != 3 or len(set(r.stdout.splitlines())) != 1:
                fails.append(f"children of one seed: {r.stdout!r} {r.stderr}")
    print("\n".join(f"FAIL {f}" for f in fails) or "the hashes' seed: ok")
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
