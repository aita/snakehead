#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""What a run of the inference leaves out changes nothing (compiler/ocaml/src/semantic/unchanged.ml).

    python tests/check_again_test.py [--shard K/N] [--forms as-is,unhinted,dynamic] [--verify] [-j N] [NAME ...]

A run of the inference does not check a body again that it is known to say nothing new of, and a load of the program takes the trees of the
standard modules from the load before; with SNAKEHEAD_CHECK_AGAIN=1 every run checks every body and every load makes every tree. Both give the same for each program of the tests: the exit code, the errors and warnings, and the whole checked
program as JSON (`snakehead emit hir`), which the C++ and the VM's image are made from. Each program is taken as it is, without the
hints of its functions, and without them as dynamic code, which takes the most runs. The test fails too if nothing was left out.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from typing import Any

import shard
from reuse_test import strip_hints

ROOT = Path(__file__).resolve().parent.parent
SNAKEHEAD = ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"
DIRS = ["cases", "vm/cases", "corpus", "infer", "flow", "expect", "rejects", "warnings", "tested"]
FORMS = ["as-is", "unhinted", "dynamic"]
TIMEOUT = 300
# (whose check does not end, with every body checked neither: it loads the program again and again)
ENDLESS = {("rejects/class_attribute_classvar.py", "dynamic"), ("rejects/class_default_too_many_bits.py", "dynamic")}
STATS = re.compile(r"^check: .*?program: \d+ statements, (\d+) checked.*?standard library: \d+ statements, (\d+) checked.*\n", re.M)


def by_order(program: bytes) -> bytes:
    """The checked program (`emit hir`) with its statements, variables and call sites numbered by their order: where the numbers begin is
    what the checks before the last have left, and a run that leaves bodies out counts fewer."""
    try:
        doc = json.loads(program)
    except ValueError:
        return program
    numbered: dict[str, list[tuple[dict[str, Any], str]]] = {"statement": [], "variable": [], "site": []}

    def look(x: Any, kind: str) -> None:
        if isinstance(x, dict):
            if isinstance(x.get("id"), int):
                numbered[kind].append((x, "id"))
            if isinstance(x.get("site"), int):
                numbered["site"].append((x, "site"))
            for v in x.values():
                look(v, kind)
        elif isinstance(x, list):
            for v in x:
                look(v, kind)

    for table, rows in doc.items():
        look(rows, "variable" if table == "variables" else "statement")
    for places in numbered.values():
        rank = {n: i for i, n in enumerate(sorted({x[key] for x, key in places}))}
        for x, key in places:
            x[key] = rank[x[key]]
    return json.dumps(doc).encode()


def result(cmd: list[str], cwd: Path, again: str) -> tuple[str, str, int]:
    """What the command gives in one mode: a digest of its output, the messages, and the statements checked."""
    env = {**os.environ, "SNAKEHEAD_CHECK_STATS": "1"}
    env.pop("SNAKEHEAD_CHECK_AGAIN", None)
    if again:
        env["SNAKEHEAD_CHECK_AGAIN"] = again
    try:
        r = subprocess.run(cmd, capture_output=True, cwd=cwd, env=env, timeout=TIMEOUT)
    except subprocess.TimeoutExpired:
        return "", f"more than {TIMEOUT} s", 0
    said = r.stderr.decode("utf-8", "replace")
    n = sum(int(m[1]) + int(m[2]) for m in STATS.finditer(said))
    return hashlib.sha256(by_order(r.stdout)).hexdigest(), f"exit {r.returncode}\n" + STATS.sub("", said), n


def main() -> int:
    ap = argparse.ArgumentParser(description=(__doc__ or "").split("\n")[0])
    ap.add_argument("names", nargs="*", metavar="NAME", help="programs whose path under tests/ has one of these in it (default: all)")
    ap.add_argument("--forms", default=",".join(FORMS))
    ap.add_argument("--verify", action="store_true", help="and with what would be left out done and compared, thing by thing (=verify)")
    ap.add_argument("--snakehead", type=Path, default=SNAKEHEAD)
    ap.add_argument("-j", type=int, default=os.cpu_count() or 2)
    shard.add_option(ap)
    args = ap.parse_args()
    forms = args.forms.split(",")
    programs = [p for d in DIRS for p in sorted((ROOT / "tests" / d).glob("*.py"))]
    if args.names:
        programs = [p for p in programs if any(n in p.relative_to(ROOT / "tests").as_posix() for n in args.names)]
    work = args.shard.of([(p, f) for p in programs for f in forms if (p.relative_to(ROOT / "tests").as_posix(), f) not in ENDLESS])

    with tempfile.TemporaryDirectory() as tmp:
        def one(item: tuple[Path, str]) -> tuple[str, int, int] | None:
            p, form = item
            options = ["--mode=python"] if form == "dynamic" else []
            if form == "as-is":
                file = p
            else:
                try:
                    text = strip_hints(p.read_text(encoding="utf-8"))
                except (SyntaxError, UnicodeDecodeError, ValueError):
                    return None
                file = Path(tmp) / form / p.parent.name / p.name
                file.parent.mkdir(parents=True, exist_ok=True)
                file.write_text(text, encoding="utf-8")
            cmd = [str(args.snakehead.resolve()), "emit", "hir", str(file), *options]
            now, now_said, less = result(cmd, ROOT, again="")
            ref, ref_said, most = result(cmd, ROOT, again="1")
            wrong = ""
            if args.verify:
                _, told, _ = result(cmd, ROOT, again="verify")
                wrong = "\n".join(sorted({x for x in told.splitlines() if "internal error" in x and x not in ref_said}))
            if wrong:
                wrong = f"{p.relative_to(ROOT)} ({form}): {wrong[:1500]}"
            elif now_said != ref_said:
                wrong = f"{p.relative_to(ROOT)} ({form}): what is said differs\n--- now\n{now_said[-1500:]}\n--- every body checked\n{ref_said[-1500:]}"
            elif now != ref:
                wrong = f"{p.relative_to(ROOT)} ({form}): the checked program differs"
            return wrong, less, most

        with ThreadPoolExecutor(args.j) as pool:
            found = [r for r in pool.map(one, work) if r is not None]
    failed = [w for w, _, _ in found if w]
    for w in failed:
        print("FAIL", w)
    less, most = sum(n for _, n, _ in found), sum(n for _, _, n in found)
    if not args.names and less >= most:
        failed.append("nothing was left out")
        print("FAIL nothing was left out: the two are not compared")
    print(f"{len(found)} programs, {len(failed)} differ; {less} statements checked, {most} with every body in every run")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
