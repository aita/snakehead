# SPDX-License-Identifier: MIT
"""The self-hosted compiler (tools/self_host.py) against the OCaml it is translated from: the same command gives the same
bytes on the outputs, the same files and the same exit status.

    python tests/self_host_test.py                                  # build/self-host/snakehead, every program
    python tests/self_host_test.py --exe PATH --shard 1/8
    python tests/self_host_test.py --commands cpp vm -- closure_values
    python tests/self_host_test.py --exe OUT/python/snakehead.py    # the Python, under CPython (slow)"""
from __future__ import annotations

import argparse
import hashlib
import os
import resource
import shutil
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import shard

ROOT = Path(__file__).resolve().parent.parent
OCAML = ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"
# (with what is in the directories below them: C's declarations, packages, other options' programs)
DIRS = ("tests/cases", "tests/rejects", "tests/ffi", "tests/pedantic", "tests/modules", "tests/cycles", "docs/examples")
# (@ is a directory of the run's own, whose files are compared; each program is asked all of them)
COMMANDS = {
    "cpp": ["emit", "cpp", "-o", "@"],
    "modules": ["emit", "cpp", "--config=build.cxx-modules=true", "-o", "@"],
    "vm": ["build", "--vm", "-o", "@/image.shbc"],
    "check": ["check", "-X", "no-ast-compare", "--report=effects,ranges,bounds,escapes,rewrites,types"],
    "native": ["check", "-X", "no-ast-compare", "--int=native"],   # (the constants' arithmetic is folded for what wraps)
    "python": ["check", "-X", "no-ast-compare", "--mode=python"],   # (what does not say its mode)
    "snakehead": ["check", "-X", "no-ast-compare", "--mode=snakehead"],
    "hir": ["emit", "hir", "-o", "@/hir.json"],
    "dump": ["emit", "ast"],
    "fmt": ["fmt", "--diff"],
    "annotate": ["annotate", "--diff"],
}
# What takes no program
PLAIN = [["--version"], ["--help"], [], ["nonsense"], ["check"], ["check", "no_such_file.py"], ["fmt", "no_such_file.py"], ["build", "--cc", "none", "x.py"]]

# What starts processes of its own, and what it gives its input: what these print and how they end is compared, and no files. (A cache of their own)
STARTING = [(["run", "tests/cases/locals.py"], ""), (["run", "--native", "--build-dir", "@/out", "tests/modules/zoo/zoo.py"], ""),
            (["test", "--build-dir", "@/out", "tests/pytested/app.py", "tests/pytested/tests"], ""),
            (["repl"], "def f(n):\n    return n * 2\n\nf(4)\nimport json\njson.dumps([1])\n1 / 0\n"),
            (["repl", "--mode=snakehead"], "def f(n: int) -> int:\n    return n * 2\n\nx = f(4)\nx\nx = 'a'\n"),
            (["repl"], "%mode\n%mode json\n%mode none\nimport json\n%mode json\n")]
PREBUILD = (["prebuild", "-o", "@"], "")   # (minutes: --prebuild)


def limits() -> None:
    _, most = resource.getrlimit(resource.RLIMIT_STACK)
    resource.setrlimit(resource.RLIMIT_STACK, (1 << 30 if most == resource.RLIM_INFINITY else min(1 << 30, most), most))


def answer(compiler: list[str], command: list[str], timeout: float, typed: str | None = None) -> tuple[dict[str, str], float]:
    """Each output and file of the command, by its digest (the outputs' as they are), and its seconds"""
    with tempfile.TemporaryDirectory(prefix="self_host_") as made:
        env = {**os.environ, "SNAKEHEAD_STDLIB": str(ROOT / "stdlib")}
        if typed is not None:
            env |= {"XDG_CACHE_HOME": str(Path(made, "cache"))}
        start = time.monotonic()
        try:
            r = subprocess.run([*compiler, *(c.replace("@", made) for c in command)], cwd=ROOT, env=env, capture_output=True, input=(typed or "").encode(), timeout=timeout, preexec_fn=limits, check=False)
        except subprocess.TimeoutExpired:
            return {"status": "no answer in time"}, timeout
        seconds = time.monotonic() - start
        found = {"status": str(r.returncode)}
        for name, text in (("output", r.stdout), ("errors", r.stderr)):
            found[name] = text.replace(made.encode(), b"@").replace(os.fsencode(compiler[-1]), b"snakehead").decode("utf-8", "replace")
        # (the self-hosted compiler has the VM in itself)
        found["errors"] = "".join(line for line in found["errors"].splitlines(keepends=True) if "building the register VM with" not in line)
        for f in sorted(Path(made).rglob("*")):
            if f.is_file() and typed is None:
                found[str(f.relative_to(made))] = hashlib.sha256(f.read_bytes().replace(made.encode(), b"@")).hexdigest()
        return found, seconds


def main() -> int:
    p = argparse.ArgumentParser(description=(__doc__ or "").split("\n\n", 1)[0])
    p.add_argument("--exe", type=Path, default=ROOT / "build" / "self-host" / "snakehead")
    p.add_argument("--commands", nargs="+", choices=sorted(COMMANDS), default=list(COMMANDS))
    p.add_argument("--timeout", type=float, default=900, help="seconds (the heaviest program takes some twenty alone, and more than 120 where sixteen run on four processors)")
    p.add_argument("-j", "--jobs", type=int, default=os.cpu_count() or 1)
    p.add_argument("--prebuild", action="store_true", help="snakehead prebuild too, which compiles the standard library's C++ for some minutes")
    p.add_argument("programs", nargs="*", help="names of programs, without .py (all of DIRS)")
    shard.add_option(p)
    o = p.parse_args()
    exe: Path = o.exe.resolve()
    if not exe.is_file():
        sys.exit(f"{exe}: build it with tools/self_host.py")
    ours = [sys.executable, str(exe)] if exe.suffix == ".py" else [str(exe)]
    files = sorted(f for d in DIRS for f in (ROOT / d).rglob("*.py"))
    files = [f for f in o.shard.of(files) if not o.programs or f.stem in o.programs]
    asked: list[tuple[list[str], str | None]] = [([*COMMANDS[c], str(f.relative_to(ROOT))], None) for f in files for c in o.commands]
    if not o.programs:
        asked += [(c, None) for c in PLAIN] + (STARTING if o.shard.k == 1 else []) + ([PREBUILD] if o.prebuild else [])
    different = 0
    spent = [0.0, 0.0]
    slow: list[tuple[float, float, str]] = []
    width = shutil.get_terminal_size().columns

    def one(what: tuple[list[str], str | None]) -> tuple[list[str], dict[str, str], dict[str, str], float, float]:
        command, typed = what
        most = o.timeout if typed is None else 1800
        a, ta = answer([str(OCAML)], command, most, typed)
        b, tb = answer(ours, command, most, typed)
        return command, a, b, ta, tb

    with ThreadPoolExecutor(o.jobs) as pool:
        for command, a, b, ta, tb in pool.map(one, asked):
            spent[0] += ta
            spent[1] += tb
            slow = sorted([*slow, (tb, ta, " ".join(command))], reverse=True)[:5]
            if a != b:
                different += 1
                print(f"DIFFERENT: snakehead {' '.join(command)}")
                for name in sorted(set(a) | set(b)):
                    x, y = a.get(name, "(none)"), b.get(name, "(none)")
                    if x != y:
                        lines = next(((i, j) for i, j in zip(x.split("\n"), y.split("\n")) if i != j), (x, y))
                        print(f"  {name}: {lines[0][:max(width, 200)]}\n  {' ' * len(name)}  {lines[1][:max(width, 200)]}")
    print(f"{len(asked)} commands, {different} different; seconds: OCaml {spent[0]:.0f}, self-hosted {spent[1]:.0f}")
    print("".join(f"  {tb:.0f} s, OCaml {ta:.0f}: {command}\n" for tb, ta, command in slow), end="")
    return 1 if different else 0


if __name__ == "__main__":
    sys.exit(main())
