# SPDX-License-Identifier: MIT
"""That what the benchmarks run is the original code: beside it a program may have type hints, and nothing else.

    python bench/originals.py            # check everything, and print the list bench/ORIGINALS.md begins with
    python bench/originals.py --offline  # ... but what needs the network

A program that others wrote is fetched at a pinned commit (bench/fetch.py) and run as it is, or with type hints added.
Where the compiler takes a program in neither form, the table says "does not build". CHANGES are the few edits without which a whole suite could
not be run; each has its reason, and a figure that depends on one is marked in the tables. A program of our own is held by
own.json to the text it had when it was reviewed, so a later edit of it is seen: --review writes the file again.

The measuring scripts call same() on every file they build from an original, at each run; tests/bench_originals_test.py
calls everything here.
"""
from __future__ import annotations

import argparse
import ast
import hashlib
import json
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path

BENCH = Path(__file__).resolve().parent
ROOT = BENCH.parent
OWN = BENCH / "own.json"
MARK = "†"


@dataclass(frozen=True)
class Change:
    """An edit of an original: the text that is there once, what stands in its place, and why."""
    old: str
    new: str
    why: str


# The edits that are not type hints. (In `new`, {name} is the program's class and {module} its module.)
CHANGES = {
    "are-we-fast-yet/run.py": Change(
        "    module = __import__(name.lower())\n    return getattr(module, name)\n", "    from {module} import {name}\n    return {name}\n",
        "Snakehead has no `__import__(name)`: it must know a program's modules when it compiles, and what is read from them. Two lines "
        "of the harness, run once before the timed loop; the benchmark's own files are untouched. For Snakehead's engines alone."),
}


def changed(text: str, name: str, program: str) -> str:
    """An original with the edit of CHANGES."""
    c = CHANGES[name]
    if text.count(c.old) != 1:
        raise SystemExit(f"{name} does not hold once: {c.old.strip()}")
    return text.replace(c.old, c.new.format(name=program, module=program.lower()))


class _Bare(ast.NodeTransformer):
    """A module without its type hints."""

    def function(self, node: ast.FunctionDef | ast.AsyncFunctionDef) -> ast.AST:
        self.generic_visit(node)
        node.returns = None
        node.type_params = []
        return node

    visit_FunctionDef = function
    visit_AsyncFunctionDef = function

    def visit_ClassDef(self, node: ast.ClassDef) -> ast.AST:
        # (the fields of a dataclass or a NamedTuple are what its annotations say: there they are code)
        if node.decorator_list or any(isinstance(b, ast.Name) and b.id in ("NamedTuple", "TypedDict", "Protocol") for b in node.bases):
            node.body = [s if isinstance(s, ast.AnnAssign) else self.visit(s) for s in node.body]
        else:
            self.generic_visit(node)
        node.type_params = []
        return node

    def visit_arg(self, node: ast.arg) -> ast.AST:
        node.annotation = None
        return node

    def visit_AnnAssign(self, node: ast.AnnAssign) -> ast.AST | None:
        if node.value is None:
            return None
        return ast.Assign(targets=[node.target], value=node.value)

    def visit_ImportFrom(self, node: ast.ImportFrom) -> ast.AST | None:
        return None if node.module in ("typing", "__future__") and node.level == 0 else node


def bare(text: str) -> list[str]:
    """A module's statements without hints and docstrings, a line for each part of them."""
    tree = ast.parse(text)
    if ast.get_docstring(tree) is not None:
        del tree.body[0]
    return ast.dump(_Bare().visit(tree), indent=1).splitlines()


def same(original: str, run: str, what: str) -> None:
    """Stop unless `run` is `original` with type hints at most."""
    a, b = bare(original), bare(run)
    if a != b:
        at = next((i for i, (x, y) in enumerate(zip(a, b)) if x != y), min(len(a), len(b)))
        near = "\n".join(b[max(0, at - 6):at + 4])
        raise SystemExit(f"{what} differs from its original in more than type hints, at:\n{near}")


# The programs of our own that have a form with hints and one without: (without, with)
TWINS = [(f"bench/dynamic/{n}.py", f"bench/dynamic/typed/{n}.py") for n in ("attrs", "fib", "floats", "lists", "loop")]

# What is fetched: (what, repository, commit, licence, its file, what the file must say). None of it is in this repository.
FETCHED = [
    ("are-we-fast-yet", "https://github.com/smarr/are-we-fast-yet", "18be3568b637d26f84fb6b2d2aa108436cd7cfb9",
     "several, by program (MIT, BSD, Apache-2.0, SOM's)", "LICENSE.md", "different sources and have different"),
    ("pyperformance", "https://github.com/python/pyperformance", "2ab96f98f98274d07ebfdfd66e4f021723179706", "MIT", "COPYING", "The MIT License"),
    ("duum", "https://github.com/hmofet/duum", "4eac9d5a7214e9cbe3c309d8f279153c60a62cbd", "MPL-2.0", "LICENSE", "Mozilla Public License Version 2.0"),
    ("aobench", "https://github.com/syoyo/aobench", "590a98d00a72526a7f3bd9b5065213dd00fd94fe", "BSD-3-Clause", "COPYING", "Redistribution and use in source"),
]

# Programs written here after one of others, in another form: no figure of theirs is the original's. (bench/bench.py marks them.)
PORTS = {
    "aobench": "a port of ao.c, which has no Python original: vectors are objects with operators, the random numbers are CPython's and "
               "not drand48(), one grey value a pixel and not three, a checksum and not a picture. bench.py times ao.c itself beside it.",
    "nbody": "after the Benchmarks Game's. Beside pyperformance's program, which was made from that one: bodies are objects and not tuples of "
             "lists, the pairs come from two index loops and not from a list made before, `math.sqrt` and not `** -1.5`. bench/pyperformance "
             "measures that program as it is.",
    "bintrees": "after the Benchmarks Game's, and not compared with it: the network this was written on does not reach its repository "
                "(salsa.debian.org), so what differs is not known.",
}
PORTED = {**{f"tools/bench_drafts/langs/{d}/{n}.{x}": n for n in PORTS for d, x in (("c", "c"), ("cpp", "cpp"), ("rust", "rs"), ("snakehead", "py"))
             if (d, n) != ("snakehead", "aobench")},
          "tests/corpus/aobench.py": "aobench", "bench/bintrees_gc/bintrees.py": "bintrees", "bench/bintrees_gc/bintrees_run.cpp": "bintrees",
          "bench/bintrees_gc/run.py": "bintrees"}

# The scripts that measure, which are no programs that are measured
TOOLS = {f"bench/{x}" for x in (
    "bench.py fetch.py instructions.py originals.py selfhost.py awfy/measure.py awfy/typed.py dict/run.py duum/measure.py dynamic/measure.py "
    "host_frames/speed.py log/cost.py pyperformance/measure.py re/compare.py relations/measure.py shadow_stack/measure.py shadow_stack/versus.py "
    "stdlib/measure.py threads/measure.py vm_jit/measure.py "
    "vm_jit/mir.py vm_jit/rivals.py").split()}


def programs() -> list[str]:
    """Every program of this repository that a benchmark measures, and what it is linked or run with."""
    r = subprocess.run(["git", "ls-files", "--cached", "--others", "--exclude-standard", "bench", "tools/bench_drafts/langs", "tests/corpus/aobench.py",
                        "tests/corpus/pixels.py"], cwd=ROOT, capture_output=True, text=True, check=True)
    return sorted(f for f in r.stdout.splitlines() if Path(f).suffix in (".py", ".c", ".cpp", ".h", ".inc", ".mjs", ".rs") and f not in TOOLS
                  and f != "tools/bench_drafts/langs/run.py" and (ROOT / f).exists())


def digest(path: str) -> str:
    return hashlib.sha256((ROOT / path).read_bytes().replace(b"\r\n", b"\n")).hexdigest()


def own() -> dict[str, dict[str, str]]:
    found: dict[str, dict[str, str]] = json.loads(OWN.read_text(encoding="utf-8"))
    return found


def check(*where: str) -> None:
    """Stop unless the programs under these directories, or of these names, are the reviewed ones. Every measuring script calls it."""
    said = problems(where)
    if said:
        raise SystemExit("\n".join([*said, "if they should be so: python bench/originals.py --offline --review, and say why in the commit"]))


def problems(where: tuple[str, ...] = ("",)) -> list[str]:
    """What is wrong with the programs of this repository whose paths start so."""
    said, held = [], {f: x for f, x in own().items() if f.startswith(where)}
    for f in programs():
        if not f.startswith(where):
            continue
        if f not in held:
            said.append(f"{f} is not in bench/own.json")
        elif held[f]["sha256"] != digest(f):
            said.append(f"{f} is not the program that was reviewed")
    said += [f"bench/own.json names {f}, which is not there" for f in held if f not in programs()]
    for a, b in TWINS:
        if not b.startswith(where):
            continue
        try:
            same((ROOT / a).read_text(encoding="utf-8"), (ROOT / b).read_text(encoding="utf-8"), b)
        except SystemExit as problem:
            said.append(str(problem))
    return said


def review() -> None:
    """Write own.json for the programs as they are now, with the notes that it has."""
    held = own() if OWN.exists() else {}
    lines = []
    for f in programs():
        entry = {"sha256": digest(f)} | ({"port": PORTED[f]} if f in PORTED else {}) | ({"note": held[f]["note"]} if "note" in held.get(f, {}) else {})
        lines.append(f" {json.dumps(f)}: {json.dumps(entry)}")
    OWN.write_text("{\n" + ",\n".join(lines) + "\n}\n", encoding="utf-8")


def fetched() -> list[str]:
    """What is wrong with the programs of others, as the scripts build them."""
    sys.path[:0] = [str(BENCH), str(BENCH / "awfy")]
    import importlib.util

    import fetch
    import measure as awfy
    import typed

    said = []
    for what, url, commit, _, file, says in FETCHED:
        where = fetch.checkout(url, commit)   # (which stops where a file is not the commit's)
        if says not in (where / file).read_text(encoding="utf-8"):
            said.append(f"{what}: {file} is not the licence it was")
    suite = awfy.Suite({})
    for name in awfy.PROGRAMS:
        for hints in (False, True):
            if not hints or name in typed.programs():
                suite.copy(name, hints, ROOT / "build" / "originals" / ("typed" if hints else "plain") / name)   # (which compares each file)

    def script(name: str):   # type: ignore[no-untyped-def]
        spec = importlib.util.spec_from_file_location(f"{name}_measure", BENCH / name / "measure.py")
        assert spec and spec.loader
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        return module

    pyperformance, duum = script("pyperformance"), script("duum")
    for name in pyperformance.PROGRAMS:
        if pyperformance.source(name).read_bytes() != pyperformance.original(name).read_bytes():
            said.append(f"pyperformance's {name} is not the original")
    replay, _ = duum.program()
    for path in (replay.parent / "duum").iterdir():
        if path.read_bytes() != (fetch.checkout(duum.URL, duum.COMMIT) / "duum" / path.name).read_bytes():
            said.append(f"duum's {path.name} is not the original")
    for script_, i in ((awfy, 0), (pyperformance, 1), (duum, 2)):
        if (script_.URL, script_.COMMIT) != FETCHED[i][1:3]:
            said.append(f"{FETCHED[i][0]} is measured at another commit than the one listed")
    return said


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--offline", action="store_true", help="only what is in this repository")
    ap.add_argument("--review", action="store_true", help="write own.json: the programs of this repository are as they should be")
    a = ap.parse_args()
    if a.review:
        review()
    said = problems() + ([] if a.offline else fetched())
    print("| fetched | commit | licence |\n|---|---|---|")
    for what, url, commit, licence, _, _ in FETCHED:
        print(f"| [{what}]({url}) | {commit[:12]} | {licence} |")
    print("\n| edit that is no type hint | why |\n|---|---|")
    for name, c in CHANGES.items():
        print(f"| {name}: `{' '.join(c.old.split())}` becomes `{' '.join(c.new.split())}` | {c.why} |")
    print("\n| port | what differs from its original |\n|---|---|")
    for name, why in PORTS.items():
        print(f"| {name} | {why} |")
    print(f"\n{len(programs())} programs and parts of them in this repository, {len(TWINS)} pairs with and without hints.")
    for x in said:
        print(f"WRONG: {x}")
    return int(bool(said))


if __name__ == "__main__":
    sys.exit(main())
