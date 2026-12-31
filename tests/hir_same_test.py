# SPDX-License-Identifier: MIT
"""Two compilers give the same HIR for programs, or the same error (its place and text), and the same warnings of every kind.
For a change of the checker that is to change nothing (docs/design/hir-check.md).

    git worktree add ../base REV && python tests/hir_same_test.py --base ../base [DIR_OR_FILE...] [--shard I/N]

BASE is another tree of this repository; tests/hir_docs is copied into it where it has none, and both are built.
Default: tests/cases tests/rejects tests/infer tests/modules
"""
from __future__ import annotations

import argparse
import hashlib
import os
import shutil
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DOCS = "compiler/ocaml/tests/hir_docs"


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("paths", nargs="*", default=["tests/cases", "tests/rejects", "tests/infer", "tests/modules"])
    ap.add_argument("--base", required=True, type=Path)
    ap.add_argument("--shard", default="1/1")
    ap.add_argument("--no-build", action="store_true")
    ap.add_argument("--keep", type=Path, help="keep the documents here; the base's that are there already are not made again")
    args = ap.parse_args()
    base = args.base.resolve()
    if not (base / DOCS).exists():
        shutil.copytree(ROOT / DOCS, base / DOCS)
    if not args.no_build:
        for tree in (base, ROOT):
            subprocess.run(["dune", "build", f"./{DOCS}/hir_docs.exe"], cwd=tree, check=True, stderr=subprocess.DEVNULL)
    shard, shards = map(int, args.shard.split("/"))
    # (a path without blanks, relative to the root: both run on this tree's programs)
    sources = [os.path.relpath(q.resolve(), ROOT) for p in args.paths for q in (sorted(Path(p).rglob("*.py")) if Path(p).is_dir() else [Path(p)])][shard - 1::shards]
    jobs = os.cpu_count() or 2
    chunks = [range(i, min(i + 40, len(sources))) for i in range(0, len(sources), 40)]
    # (a document's numbers depend on the programs read before it in the same process: a kept one is that of the same list)
    names = [hashlib.sha1("\n".join(sources[j] for j in c).encode()).hexdigest()[:8] + "+" + sources[i].replace("/", "+") for c in chunks for i in c]
    with tempfile.TemporaryDirectory() as made:
        tmp = args.keep or Path(made)
        tmp.mkdir(parents=True, exist_ok=True)
        seconds = {}

        def run(how: str, exe: Path, part: int) -> None:
            if how == "base" and all((tmp / f"base-{names[i]}.warnings").exists() for i in chunks[part]):
                return
            listed = tmp / f"{how}.list{names[chunks[part][0]]}"
            listed.write_text("".join(f"{sources[i]} {tmp}/{how}-{names[i]}\n" for i in chunks[part]))
            r = subprocess.run([exe, listed], capture_output=True, text=True, cwd=ROOT, env=os.environ | {"SNAKEHEAD_STDLIB": str(ROOT / "stdlib")})
            if r.returncode:
                print(f"FAIL {how}: {r.stderr[-500:]}")

        with ThreadPoolExecutor(jobs) as pool:
            for how, tree in (("base", base), ("here", ROOT)):
                before = os.times().children_user
                list(pool.map(lambda part: run(how, tree / "_build/default" / DOCS / "hir_docs.exe", part), range(len(chunks))))
                seconds[how] = os.times().children_user - before
        bad = errors = warned = 0
        for i, s in enumerate(sources):
            wrong = []
            for suffix, what in (("", "HIR"), (".warnings", "warnings")):
                a, b = tmp / f"base-{names[i]}{suffix}", tmp / f"here-{names[i]}{suffix}"
                if not a.exists() or not b.exists() or a.read_bytes() != b.read_bytes():
                    wrong.append(what)
            first = (tmp / f"base-{names[i]}")
            errors += first.exists() and first.read_bytes()[:6] == b"error "
            warned += (tmp / f"base-{names[i]}.warnings").exists() and (tmp / f"base-{names[i]}.warnings").stat().st_size > 0
            if wrong:
                bad += 1
                print(f"FAIL {s}: {', '.join(wrong)} ({names[i]})")
    print(f"{len(sources)} programs, {errors} of them errors, {warned} with warnings: {len(sources) - bad} the same, {bad} not; "
          f"user time {seconds['base']:.0f} s of the base, {seconds['here']:.0f} s here")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
