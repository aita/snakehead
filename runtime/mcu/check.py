# SPDX-License-Identifier: MIT
"""Run programs on a board's emulator and compare them with CPython.

    python runtime/mcu/check.py --board gba [--vm] [-j N] [-o DIR] PROGRAM.py... [-- BUILD OPTIONS]

Each program is built with runtime/mcu/build.py and run; its standard output and whether it ended
well must be CPython's (the interpreter running this one: 3.14, tests/oracle.py). An uncaught
exception's report goes to the same device as the output, so for such a program only the lines
CPython prints on its standard output are compared, as the start of the board's. One line a
program, then the counts. The runtime is compiled once for each of the N workers, and kept.
"""
from __future__ import annotations

import argparse
import concurrent.futures
import os
import pathlib
import queue
import shutil
import signal
import subprocess
import sys

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parent.parent

sys.path.insert(0, str(ROOT / "tests"))
from oracle import require_oracle  # noqa: E402


def run_group(cmd: list[str], timeout: float) -> subprocess.CompletedProcess[bytes]:
    """subprocess.run with a timeout that ends what the command started too (the emulator)."""
    with subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, start_new_session=True) as p:
        try:
            out, err = p.communicate(timeout=timeout)
        except subprocess.TimeoutExpired:
            os.killpg(p.pid, signal.SIGKILL)
            raise
    return subprocess.CompletedProcess(cmd, p.returncode, out, err)


def main() -> int:
    argv, extra = sys.argv[1:], []
    if "--" in argv:
        argv, extra = argv[:argv.index("--")], argv[argv.index("--") + 1:]
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("programs", nargs="+")
    ap.add_argument("--board", default="gba")
    ap.add_argument("--vm", action="store_true")
    ap.add_argument("-j", "--jobs", type=int, default=3)
    ap.add_argument("-o", "--out", default="build/consoles")
    ap.add_argument("--timeout", type=float, default=120)
    a = ap.parse_args(argv)
    require_oracle("runtime/mcu/check.py")
    base = pathlib.Path(a.out).resolve()
    workers: queue.SimpleQueue[pathlib.Path] = queue.SimpleQueue()
    for i in range(a.jobs):
        workers.put(base / f"{a.board}{'-vm' if a.vm else ''}-{i}")

    env = dict(os.environ, PYTHONPATH=os.pathsep.join([str(ROOT / "cpython-compat"), str(HERE / "host")]), PYTHONHASHSEED="0")

    def run(program: str) -> tuple[str, str]:
        p = pathlib.Path(program).resolve()
        want = subprocess.run([sys.executable, p.name], cwd=p.parent, env=env, capture_output=True, timeout=a.timeout)
        out = workers.get()
        try:
            shutil.rmtree(out / "gen", ignore_errors=True)   # (another program's sources)
            cmd = [sys.executable, str(HERE / "build.py"), str(p), "--board", a.board, "-o", str(out), "--run", *extra]
            # (one VM for every program: compiling one for each takes a minute)
            r = run_group(cmd + (["--vm", "--whole-vm"] if a.vm else []), a.timeout)
        except subprocess.TimeoutExpired:
            return program, "timeout"
        finally:
            workers.put(out)
        if not r.stdout:
            text = r.stderr.decode(errors="replace").strip().splitlines()
            return program, "not built: " + (text[-1] if text else "")[:160]
        got = r.stdout.split(b"\n", 1)[1]
        if want.returncode == 0:
            same = got == want.stdout and r.returncode == 0
        else:
            same = got.startswith(want.stdout) and r.returncode != 0
        if same:
            return program, "ok"
        for g, w in zip(got.splitlines() + [b"(end)"], want.stdout.splitlines() + [b"(end)"]):
            if g != w:
                return program, f"differs (status {r.returncode}): {g[:120]!r}, CPython {w[:80]!r}"
        return program, f"differs (status {r.returncode}, CPython {want.returncode})"

    counts: dict[str, int] = {}
    with concurrent.futures.ThreadPoolExecutor(a.jobs) as ex:
        for program, result in ex.map(run, a.programs):
            print(f"{pathlib.Path(program).stem}: {result}", flush=True)
            kind = result.split(":")[0].split(" (")[0]
            counts[kind] = counts.get(kind, 0) + 1
    print(", ".join(f"{n} {k}" for k, n in sorted(counts.items(), key=lambda c: -c[1])))
    return 0 if set(counts) == {"ok"} else 1


if __name__ == "__main__":
    sys.exit(main())
