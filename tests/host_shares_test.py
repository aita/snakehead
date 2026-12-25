# SPDX-License-Identifier: MIT
"""build(host_shares=True): what a host has to say before threads of its own use a program's objects (docs/hosts.md).

    python tests/host_shares_test.py [--snakehead PATH]

tests/hosts/shares, built once for each thing its host may do, with the word in the project file and without it:
Handle::share() that does not compile, begin_sharing() and a second thread that end with a fatal error which names the
word, and the program with it, used by two threads. Needs the compiler, and clang++.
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
HOST = ROOT / "tests" / "hosts" / "shares"
WORD = "build(host_shares=True)"

# the host's macro, the word said or not: how far it comes ("build": the build's error), and a text it has to give
CASES: dict[str, tuple[str, bool, str, list[str]]] = {
    "one thread": ("ONE", False, "runs", ["1000 ['first']"]),
    "share(), not said": ("SHARES", False, "build", ["Handle::share()", WORD]),
    "share(), said": ("SHARES", True, "runs", ["2000 ['first', 'other']"]),
    "begin_sharing(), not said": ("BEGINS", False, "ends", ["begin_sharing()", WORD]),
    "begin_sharing(), said": ("BEGINS", True, "runs", ["1000 ['first']"]),
    "a second thread, not said": ("ENTERS", False, "ends", ["a second thread enters", WORD]),
}


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--snakehead", default=str(ROOT / "_build" / "default" / "compiler" / "bin" / "main.exe"))
    a = ap.parse_args()

    def one(case: tuple[str, tuple[str, bool, str, list[str]]]) -> str | None:
        name, (macro, said, how, texts) = case
        with tempfile.TemporaryDirectory() as tmp:
            project = Path(tmp) / "snakehead.build"
            project.write_text(
                f"build(main={str(HOST / 'shares_run.cpp')!r}, defines=[{macro!r}]{', host_shares=True' if said else ''})\n", encoding="utf-8"
            )
            b = subprocess.run(
                [a.snakehead, "build", str(HOST / "shares.py"), "--project", str(project), "--modules", "-o", tmp], capture_output=True, text=True
            )
            if b.returncode != 0:
                came, text = "build", b.stdout + b.stderr
            else:
                r = subprocess.run([b.stdout.splitlines()[-1]], capture_output=True, text=True, timeout=120)
                came, text = "runs" if r.returncode == 0 else "ends", r.stdout + r.stderr
        if came == how and all(t in text for t in texts):
            return None
        return f"{name}: {came}, expected {how} with {texts}:\n{text[-1500:]}"

    with ThreadPoolExecutor(max(1, (os.cpu_count() or 2) // 2)) as pool:
        wrong = [w for w in pool.map(one, CASES.items()) if w is not None]
    print("\n".join([*wrong, f"{len(CASES) - len(wrong)} of {len(CASES)} as they should be"]))
    return 1 if wrong else 0


if __name__ == "__main__":
    sys.exit(main())
