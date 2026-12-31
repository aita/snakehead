# SPDX-License-Identifier: MIT
"""Measures the port of the C++ printer (docs/design/self-hosting.md): the OCaml printer, the port
compiled by Snakehead and the port under CPython doing the same work (replay.ml and print_cpp.py
--trees: decode a program's trees, print each whole and split in every way, digest its functions).

    python tests/selfhost_test.py --compiled     # builds build/selfhost, and checks the output
    python bench/selfhost.py [--runs 3] [--compiled EXE ...]

Prints Markdown: the seconds of each step over the corpus's trees (the header form), the fastest of
--runs passes for each program; the peak resident memory over the whole corpus, over the largest
tree alone and over nothing (the process itself); and what the dump adds to `snakehead emit cpp`.
"""
from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tests"))

from selfhost_test import PORT, generate, programs  # noqa: E402

TIME = "/usr/bin/time"
DUNE = ROOT / "_build" / "default" / "compiler" / "ocaml"


def measured(cmd: list[str]) -> tuple[str, float]:
    """A command's output and its peak resident memory in MiB, by GNU time: the peak wait4() gives
    begins with this process's own, which the child has until it runs the command."""
    r = subprocess.run([TIME, "-f", "%M", *cmd], capture_output=True, text=True)
    if r.returncode != 0:
        raise SystemExit(f"{cmd[0]}: exit status {r.returncode}\n{r.stdout}{r.stderr}")
    return r.stdout, int(r.stderr.splitlines()[-1]) / 1024


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--runs", type=int, default=3, help="passes over each program (default 3)")
    ap.add_argument("--compiled", action="append", default=[], type=Path, help="the port as Snakehead compiled it (several are compared)")
    args = ap.parse_args()
    built = args.compiled or sorted((ROOT / "build" / "compiler" / "python").glob("*-release/print_cpp.exe"))
    main_exe = DUNE / "src" / "cli" / "main.exe"
    implementations = {
        "OCaml": [str(DUNE / "tests" / "cpp_tree" / "replay.exe")],
        **{f"Snakehead ({exe})" if len(built) > 1 else "Snakehead": [str(exe), "--trees"] for exe in built},
        "CPython": [sys.executable, str(PORT / "print_cpp.py"), "--trees"],
    }
    with tempfile.TemporaryDirectory() as tmp:
        out = Path(tmp)
        with ThreadPoolExecutor(os.cpu_count()) as pool:
            done = list(pool.map(lambda p: (p, generate(main_exe, out, *p, "headers")[1]), programs()))
        ok = [p for p, error in done if error == ""]
        trees = [out / f"headers.{name}.json" for name, _ in ok]
        (out / "files").mkdir()
        lists = {"corpus": trees, "largest": [max(trees, key=lambda t: t.stat().st_size)], "nothing": []}
        for k, ts in lists.items():
            (out / f"{k}.list").write_text("".join(f"{t} {out / 'files'}\n" for t in ts), encoding="utf-8")
        size = sum(t.stat().st_size for t in trees)
        cpp = sum(f.stat().st_size for f in (out / "want").rglob("*") if f.is_file() and f.suffix in (".hpp", ".cpp"))
        print(f"{len(trees)} programs: {size / 1e6:.1f} MB of JSON for {cpp / 1e6:.1f} MB of C++; "
              f"the largest tree {lists['largest'][0].name}, {lists['largest'][0].stat().st_size / 1e6:.2f} MB\n")
        print("| | decode (s) | print (s) | digests (s) | peak, corpus (MiB) | peak, largest tree | peak, nothing |")
        print("|---|---|---|---|---|---|---|")
        for name, cmd in implementations.items():
            text, _ = measured([*cmd, "--repeat", str(args.runs), str(out / "corpus.list")])
            steps = [re.search(rf"{s} ([\d.]+) s", text) for s in ("decode", "print", "digests")]
            peaks = [measured([*cmd, str(out / f"{k}.list")])[1] for k in lists]
            print("| " + " | ".join([name, *(f"{float(m.group(1)):.3f}" for m in steps if m), *(f"{p:.1f}" for p in peaks)]) + " |")
        # the dump: the same programs one after another, with it and without
        seconds = {}
        for dump in (False, True):
            t = time.perf_counter()
            for _, file in ok[::4]:
                option = ["-X", f"dump-cpp-tree={out / 't.json'}"] if dump else []
                subprocess.run([str(main_exe), "emit", "cpp", str(ROOT / file), "-o", str(out / "files"), *option], check=True, capture_output=True)
            seconds[dump] = time.perf_counter() - t
        n = len(ok[::4])
        print(f"\n`snakehead emit cpp` of {n} programs: {seconds[False] / n * 1000:.1f} ms each, with -X dump-cpp-tree {seconds[True] / n * 1000:.1f} ms")
    return 0


if __name__ == "__main__":
    sys.exit(main())
