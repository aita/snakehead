# SPDX-License-Identifier: MIT
"""MIR's JIT in the register VM (docs/design/mir-vm.md): a shvm is built with it, and all that tests it is run, one after the other, as each takes the
whole machine and some answers have to come within seconds. x86-64 Linux alone; elsewhere it says so and is done.

    python tests/vm_mir_test.py [--set quick|checks|all] [--snakehead EXE] [--shvm SHVM] [--cxx CXX] [--jit-cxx CLANG] [--seeds N]

`quick`: the compiler's own tests, each program of backend/vm/test.py in all its ways, the repository's programs, random ones, and tests/vm_jit_test.py with
MIR's JIT on. `checks`: the same programs under the collector's stress (a collection, and another thread's turn, at nearly every safe point), and more
random ones. --shvm: one that is built already (runtime/vm/build.py --mir), in place of the first build.
"""

from __future__ import annotations

import argparse
import os
import platform
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PROGRAMS = ["two", "same", "functions", "methods", "values", "anys", "makes", "slices", "generators", "mixed", "cases", "entries", "apart", "operators", "truths", "dropped", "threads", "divided"]
RANDOM = ["--lists", "--dynamic", "--objects", "--calls"]
OWN = [["py_test.py"], ["natives_test.py"], ["x64_test.py", "--seeds", "0:150"], ["alloc_test.py"], ["ops_test.py"]]
failed: list[str] = []


def run(what: str, *command: str, env: dict[str, str] | None = None) -> bool:
    t = time.monotonic()
    r = subprocess.run(command, cwd=ROOT, env={**os.environ, **(env or {})}, capture_output=True, text=True, errors="replace")
    good = r.returncode == 0
    print(f"{'ok  ' if good else 'FAIL'} {what} ({time.monotonic() - t:.0f} s)", flush=True)
    if not good:
        failed.append(what)
        print("\n".join((r.stdout + r.stderr).splitlines()[-25:]), flush=True)
    return good


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--set", default="quick", choices=["quick", "checks", "all"])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--shvm", type=Path)
    ap.add_argument("--cxx", default="clang++")
    ap.add_argument("--jit-cxx", default="clang++")
    ap.add_argument("--seeds", type=int, default=60)
    a = ap.parse_args()
    if not sys.platform.startswith("linux") or platform.machine() != "x86_64":
        print("MIR's JIT is for x86-64 Linux: nothing to test here")
        return 0
    exe, build = str(a.snakehead.resolve()), [sys.executable, "runtime/vm/build.py", "--cxx", a.cxx, "--jit-cxx", a.jit_cxx, "--jit"]
    out = ROOT / "build" / "vm-mir"
    shvm = a.shvm.resolve() if a.shvm else out / "shvm"
    if not a.shvm and not run("shvm with MIR's compiler", *build, "--mir", exe, "-o", str(out)):
        return 1

    def programs(of: Path, names: list[str], *more: str) -> None:
        for name in names:
            run(f"{name}, {of.parent.name}", sys.executable, "backend/vm/test.py", "--shvm", str(of), "--snakehead", exe, *more, name)

    if a.set != "checks":
        for command in OWN:
            run(" ".join(command), sys.executable, f"backend/tests/{command[0]}", *command[1:])
        programs(shvm, PROGRAMS)
        run("corpus", sys.executable, "backend/vm/test.py", "--shvm", str(shvm), "--snakehead", exe, "corpus")
        for kind in RANDOM:
            run(f"random {kind}", sys.executable, "backend/vm/test.py", "--shvm", str(shvm), "--snakehead", exe, "random", kind, "--seeds", str(a.seeds))
        # (the compiler's runtime wants a range of addresses too: without room for it the VM goes on with its baseline)
        small = shvm.parent / "small.shbc"
        if run("a program of its own", exe, "build", "--vm", "tests/cases/int_big.py", "-o", str(small)):
            for env in ({}, {"SNAKEHEAD_VM_MIR": "1"}):
                run("1.5 GB of addresses" + "".join(f", {k}={v}" for k, v in env.items()), "sh", "-c", 'ulimit -v 1500000; exec "$@"', "sh", str(shvm), str(small), env=env)
        for env in ({}, {"SNAKEHEAD_VM_MIR": "1"}):
            run("vm_jit_test.py" + "".join(f", {k}={v}" for k, v in env.items()), sys.executable, "tests/vm_jit_test.py", "--shvm", str(shvm), "--snakehead", exe, env=env)
    if a.set != "quick":
        stress = ROOT / "build" / "vm-mir-stress"
        if run("shvm under the collector's stress", *build, "--gc-stress", "--mir", exe, "-o", str(stress)):
            programs(stress / "shvm", PROGRAMS, "--patience", "60")
        loading = ROOT / "build" / "vm-mir-loading"
        if run("shvm that loads modules", *build, "--loading", "--mir", exe, "-o", str(loading)):
            run("loading_test.py, SNAKEHEAD_VM_MIR=1", sys.executable, "tests/loading_test.py", "--shvm", str(loading / "shvm"), "--snakehead", exe, "--fuzz", "300", env={"SNAKEHEAD_VM_MIR": "1"})
        for kind in RANDOM:
            run(f"random {kind}, others", sys.executable, "backend/vm/test.py", "--shvm", str(shvm), "--snakehead", exe, "random", kind, "--first", "100000", "--seeds", str(4 * a.seeds))
    print("ALL OK" if not failed else f"{len(failed)} FAILED: " + "; ".join(failed))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
