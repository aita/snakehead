#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""A program is the same whether its standard modules come from the library's store or are made with it (compiler/ocaml/src/semantic/library_store.ml).

    python tests/library_store_test.py [--parts state,files,programs] [--shard K/N] [--forms as-is,unhinted,dynamic] [-j N] [NAME ...]

`state`: for every module of stdlib/, all that the compiler holds in any table once it has loaded a program that imports the module
(compiler/ocaml/tests/program_state). A table that a load fills and the store does not keep differs here, and nobody has to know that there
is one. `files`: a file that is cut, damaged, of another source or of another place; no cache; two at once. `programs`: the
programs of the tests, with SNAKEHEAD_LIBRARY_STORE=0 and with the store: the exit code, the errors and warnings, and the whole checked program as JSON
(`snakehead hir`), which the C++ and the VM's image are made from; and once with =verify, which compares each module's tree.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import shard
from reuse_test import strip_hints

ROOT = Path(__file__).resolve().parent.parent
BUILD = ROOT / "_build" / "default" / "compiler" / "ocaml"
SNAKEHEAD = BUILD / "src" / "cli" / "main.exe"
STATE = BUILD / "tests" / "program_state" / "program_state.exe"
STDLIB = ROOT / "stdlib"
DIRS = ["cases", "vm/cases", "corpus", "infer", "flow", "expect", "rejects", "warnings", "tested"]
FORMS = ["as-is", "unhinted", "dynamic"]
TIMEOUT = 300
# (whose check does not end, with the store or without: check_again_test.py)
ENDLESS = {("rejects/class_attribute_classvar.py", "dynamic"), ("rejects/class_default_too_many_bits.py", "dynamic")}
# (names that the compiler knows itself: an import of one alone loads no file)
NO_FILE = {"concurrent", "concurrent.futures._base", "concurrent.futures.thread"}
# (what a build reads and no program imports)
NO_MODULE = {"snakehead_system_build"}


def modules() -> list[str]:
    names = []
    for p in sorted(STDLIB.rglob("*.py")):
        parts = p.relative_to(STDLIB).with_suffix("").parts
        if parts[0] != "nofiles":
            names.append(".".join(parts[:-1] if parts[-1] == "__init__" else parts))
    return [n for n in names if n not in NO_MODULE]


def names_of_fields() -> dict[int, str]:
    """The compiler's modules by their place in the executable, as program_state writes it."""
    symbols = subprocess.run(["nm", str(STATE)], capture_output=True, text=True, check=True).stdout
    at = {m[2]: int(m[1], 16) for m in re.finditer(r"^([0-9a-f]+) \w (caml\w+)$", symbols, re.M)}
    return {a - at["caml_globals"]: n.removeprefix("caml") for n, a in at.items() if re.fullmatch(r"caml[A-Z]\w*", n)}


def state(jobs: int, shown: shard.Shard, tmp: Path) -> list[str]:
    if shutil.which("dune"):   # (the CI has it built: .github/workflows/ci.yml)
        subprocess.run(["dune", "build", "./" + STATE.relative_to(ROOT / "_build" / "default").as_posix()], cwd=ROOT, check=True)
    where = names_of_fields()
    # (the files are made from a copy of stdlib/, as those of a package are: no path of that place may be left in what a program here has)
    elsewhere = tmp / "made_from" / "stdlib"
    shutil.copytree(STDLIB, elsewhere, ignore=shutil.ignore_patterns("__pycache__"))
    away = {**os.environ, "SNAKEHEAD_STDLIB": str(elsewhere)}

    def one(item: tuple[str, str]) -> str:
        name, marker = item
        key = f"{name.replace('.', '_')}{'_dynamic' if marker else ''}"
        store = tmp / "state" / key
        store.mkdir(parents=True)
        program = tmp / "state" / f"use_{key}.py"
        program.write_text(f"{marker}import {name}\n", encoding="utf-8")
        subprocess.run([str(STATE), "--make", str(store), name], capture_output=True, cwd=ROOT, env=away, timeout=TIMEOUT, check=True)
        if name not in NO_FILE and not list(store.rglob("*.unit")):
            return f"import {name}: no file was made"
        alone, stored = (subprocess.run([str(STATE), str(program), *extra], capture_output=True, text=True, cwd=ROOT, timeout=TIMEOUT, check=True).stdout
                         for extra in ([], ["--store", str(store)]))
        if len(alone.splitlines()) < 1000:
            return f"import {name}: the state is not told"
        a, b = (dict(line.split() for line in out.splitlines()) for out in (alone, stored))
        differs = []
        for k in a:
            if a[k] != b.get(k):
                offset, field = k.split("/")
                differs.append(f"{where.get(int(offset), offset)}, value {field} ({k})")
        return f"import {name}{' in dynamic code' if marker else ''}: differs in {'; '.join(differs)}" if differs else ""

    with ThreadPoolExecutor(jobs) as pool:
        return [w for w in pool.map(one, shown.of([(m, k) for m in modules() for k in ("", "# snakehead: mode=python\n")])) if w]


def run(snakehead: Path, cmd: list[str], mode: str, cache: Path, **env: str) -> tuple[str, str]:
    """What the command gives: a digest of its output, the exit code with the messages."""
    e = {**os.environ, "SNAKEHEAD_CACHE_DIR": str(cache), "SNAKEHEAD_LIBRARY_STORE": mode, **env}
    e.pop("SNAKEHEAD_CHECK_AGAIN", None)
    try:
        r = subprocess.run([str(snakehead), *cmd], capture_output=True, cwd=ROOT, env=e, timeout=TIMEOUT)
    except subprocess.TimeoutExpired:
        return "", f"more than {TIMEOUT} s"
    return hashlib.sha256(r.stdout).hexdigest(), f"exit {r.returncode}\n" + r.stderr.decode("utf-8", "replace")


def files(snakehead: Path, tmp: Path) -> list[str]:
    wrong = []
    program = tmp / "uses_re.py"
    program.write_text("import csv\nimport re\n\nprint(re.sub('a', 'b', 'banana'), csv.QUOTE_ALL)\n", encoding="utf-8")
    cmd = ["emit", "hir", str(program)]
    ref = run(snakehead, cmd, "0", tmp / "none")
    if ref[1] != "exit 0\n":
        return [f"files: the program does not pass: {ref[1]}"]
    if (tmp / "none" / "library").exists():
        wrong.append("SNAKEHEAD_LIBRARY_STORE=0 writes files")

    def same(what: str, cache: Path, **env: str) -> None:
        if run(snakehead, cmd, "", cache, **env) != ref:
            wrong.append(f"files: {what}: not as without the store")

    cache = tmp / "files"
    same("made at the first use", cache)
    units = sorted((cache / "library").rglob("*.unit"))
    if not any(u.name == "re._parser.unit" for u in units):
        return [*wrong, f"files: nothing was written: {units}"]
    before = {u: u.stat().st_mtime_ns for u in units}
    same("read", cache)
    if {u: u.stat().st_mtime_ns for u in units} != before:
        wrong.append("files: made again though they were there")
    for what, change in [("empty", lambda b: b""), ("cut", lambda b: b[: len(b) // 2]), ("damaged", lambda b: b[:200] + bytes([b[200] ^ 1]) + b[201:])]:
        for u in units:
            u.write_bytes(change(u.read_bytes()))
        same(what, cache)
        same(what + ", after that", cache)
        if {u: u.stat().st_size for u in units} != {u: u.stat().st_size for u in units if u.stat().st_size > 100}:
            wrong.append(f"files: {what}: not made again")
    # several at once, with no files yet
    with ThreadPoolExecutor(4) as pool:
        if any(r != ref for r in pool.map(lambda _: run(snakehead, cmd, "", tmp / "at_once"), range(4))):
            wrong.append("files: four at once: not as without the store")
    if list((tmp / "at_once").rglob("*.new")):
        wrong.append("files: four at once: a file is left half made")
    same("no cache", tmp / "unused", SNAKEHEAD_NO_CACHE="1")
    if (tmp / "unused").exists():
        wrong.append("files: SNAKEHEAD_NO_CACHE=1 writes")

    # beside the compiler, as a package brings them: read, and nothing written
    package = tmp / "package"
    (package / "library-checked").mkdir(parents=True)
    shutil.copy2(snakehead, package / snakehead.name)
    for d in filter(Path.is_dir, (cache / "library").iterdir()):
        shutil.copytree(d, package / "library-checked" / d.name)
    env = {"SNAKEHEAD_NO_CACHE": "1", "SNAKEHEAD_STDLIB": str(STDLIB)}
    if run(package / snakehead.name, cmd, "", tmp / "unused", **env) != ref:
        wrong.append("files: beside the compiler: not as without the store")
    checked = [run(package / snakehead.name, cmd, mode, tmp / "unused", SNAKEHEAD_CHECK_STATS="1", **env)[1] for mode in ("", "0")]
    if checked[0] == checked[1]:
        wrong.append("files: beside the compiler: not read")
    # ... in lib/ beside bin/, started by a link that is elsewhere
    (package / "bin").mkdir()
    (package / snakehead.name).rename(package / "bin" / snakehead.name)
    (package / "lib").mkdir()
    (package / "library-checked").rename(package / "lib" / "library-checked")
    link = tmp / "links" / "snakehead"
    link.parent.mkdir()
    link.symlink_to(package / "bin" / snakehead.name)
    for exe in (package / "bin" / snakehead.name, link):
        if run(exe, cmd, "", tmp / "unused", SNAKEHEAD_CHECK_STATS="1", **env)[1] != checked[0]:
            wrong.append(f"files: in lib/, started as {exe.relative_to(tmp)}: not read")

    # stdlib/ in another place, as a package has it: the files made here serve there; one source changed there: made again, with those that import it
    elsewhere = tmp / "moved" / "stdlib"
    shutil.copytree(STDLIB, elsewhere, ignore=shutil.ignore_patterns("__pycache__"))
    env = {"SNAKEHEAD_STDLIB": str(elsewhere)}
    bad = tmp / "bad.py"
    bad.write_text("import datetime\nimport calendar\n\nprint(calendar.nothing, datetime.date.min)\n", encoding="utf-8")
    for source in (cmd, ["check", str(bad)]):
        run(snakehead, source, "", cache)
        stamps = {u: u.stat().st_mtime_ns for u in (cache / "library").rglob("*.unit")}
        if run(snakehead, source, "", cache, **env) != run(snakehead, source, "0", cache, **env):
            wrong.append(f"files: stdlib/ elsewhere: {source[0]} is not as without the store")
        if {u: u.stat().st_mtime_ns for u in (cache / "library").rglob("*.unit")} != stamps:
            wrong.append("files: stdlib/ elsewhere: made again")
    parser = elsewhere / "re" / "_constants.py"
    parser.write_text(parser.read_text(encoding="utf-8") + "\n\nADDED = 1\n", encoding="utf-8")
    uses = tmp / "uses_added.py"
    uses.write_text("import re\nimport re._constants\n\nprint(re._constants.ADDED, re.escape('.'))\n", encoding="utf-8")
    for source in (cmd, ["emit", "hir", str(uses)]):
        now, without = (run(snakehead, source, mode, cache, **env) for mode in ("", "0"))
        if now != without or now[1] != "exit 0\n":
            wrong.append(f"files: a source changed: not as without the store: {now[1][:300]}")
    # other options are other files
    for option in (["--config=build.int=64"], ["--mode=python"]):
        if run(snakehead, [*cmd, *option], "", cache) != run(snakehead, [*cmd, *option], "0", cache):
            wrong.append(f"files: {' '.join(option)}: not as without the store")
    return wrong


def numbered_otherwise(snakehead: Path, cmd: list[str], cache: Path) -> bool:
    """Whether the two differ in the numbers of variables and statements alone, and the C++ is the same. The class of a C type is made once for a program, in whichever run of the
    inference comes to it first, and its __eq__ has a parameter with a number of that moment (Cdata_check). A program
    loaded again for a Protocol (Front.load_program) numbers the statements of what it makes after those of the first load."""
    docs, cpp = [], []
    for mode in ("", "0"):
        env = {**os.environ, "SNAKEHEAD_CACHE_DIR": str(cache), "SNAKEHEAD_LIBRARY_STORE": mode}
        doc = json.loads(subprocess.run([str(snakehead), *cmd], capture_output=True, cwd=ROOT, env=env, timeout=TIMEOUT, check=True).stdout)
        parts = [doc]
        while parts:
            part = parts.pop()
            if isinstance(part, dict):
                part.pop("id", None)
            parts += [x for x in (part.values() if isinstance(part, dict) else part) if isinstance(x, (dict, list))]
        docs.append(doc)
        with tempfile.TemporaryDirectory() as out:
            subprocess.run([str(snakehead), "emit", "cpp", *cmd[2:], "-o", out], capture_output=True, cwd=ROOT, env=env, timeout=TIMEOUT, check=True)
            cpp.append({p.name: p.read_bytes() for p in Path(out).iterdir()})
    return docs[0] == docs[1] and cpp[0] == cpp[1]


def programs(snakehead: Path, names: list[str], forms: list[str], part: shard.Shard, jobs: int, tmp: Path) -> tuple[list[str], int]:
    found = [(p, p) for d in DIRS for p in sorted((ROOT / "tests" / d).glob("*.py"))]
    # a program of several modules: tests/modules/NAME/NAME.py
    found += [(p, p / f"{p.name}.py") for p in sorted((ROOT / "tests" / "modules").iterdir()) if (p / f"{p.name}.py").exists()]
    if names:
        found = [(p, f) for p, f in found if any(n in p.relative_to(ROOT / "tests").as_posix() for n in names)]
    work = part.of([(p, f, form) for p, f in found for form in forms
                    if (p.relative_to(ROOT / "tests").as_posix(), form) not in ENDLESS and (p == f or form != "unhinted")])
    cache = tmp / "programs"

    def one(item: tuple[Path, Path, str]) -> str | None:
        p, file, form = item
        if form == "unhinted":
            try:
                text = strip_hints(file.read_text(encoding="utf-8"))
            except (SyntaxError, UnicodeDecodeError, ValueError):
                return None
            file = tmp / form / p.parent.name / p.name
            file.parent.mkdir(parents=True, exist_ok=True)
            file.write_text(text, encoding="utf-8")
        cmd = ["emit", "hir", str(file), *(["--mode=python"] if form == "dynamic" else [])]
        now, now_said = run(snakehead, cmd, "", cache)
        ref, ref_said = run(snakehead, cmd, "0", cache)
        name = f"{p.relative_to(ROOT)} ({form})"
        if now_said != ref_said:
            return f"{name}: what is said differs\n--- with the store\n{now_said[-1500:]}\n--- without\n{ref_said[-1500:]}"
        if now != ref and not numbered_otherwise(snakehead, cmd, cache):
            return f"{name}: the checked program differs"
        _, told = run(snakehead, cmd, "verify", cache)
        errors = sorted({x for x in told.splitlines() if "internal error" in x and x not in ref_said})
        return f"{name}: {' '.join(errors)[:1500]}" if errors else ""

    with ThreadPoolExecutor(jobs) as pool:
        done = [r for r in pool.map(one, work) if r is not None]
    return [w for w in done if w], len(done)


def main() -> int:
    ap = argparse.ArgumentParser(description=(__doc__ or "").split("\n")[0])
    ap.add_argument("names", nargs="*", metavar="NAME", help="programs whose path under tests/ has one of these in it (default: all)")
    ap.add_argument("--parts", default="state,files,programs")
    ap.add_argument("--forms", default=",".join(FORMS))
    ap.add_argument("--snakehead", type=Path, default=SNAKEHEAD)
    ap.add_argument("-j", type=int, default=os.cpu_count() or 2)
    shard.add_option(ap)
    args = ap.parse_args()
    parts, snakehead = args.parts.split(","), args.snakehead.resolve()
    failed: list[str] = []
    with tempfile.TemporaryDirectory() as t:
        tmp = Path(t)
        if "state" in parts and not args.names and sys.platform.startswith("linux"):
            wrong = state(args.j, args.shard, tmp)
            print(f"state: {len(wrong)} of the standard modules leave something else")
            failed += wrong
        if "files" in parts and not args.names and args.shard.k == 1:
            wrong = files(snakehead, tmp)
            print(f"files: {len(wrong)} wrong")
            failed += wrong
        if "programs" in parts:
            wrong, n = programs(snakehead, args.names, args.forms.split(","), args.shard, args.j, tmp)
            print(f"programs: {n}, {len(wrong)} differ")
            failed += wrong
    for w in failed:
        print("FAIL", w)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
