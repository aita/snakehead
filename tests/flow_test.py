# SPDX-License-Identifier: MIT
"""The flow of types holds what CPython holds (docs/design/flow-types.md, 6).

    python tests/flow_test.py [--snakehead PATH] [-j N] [--shard K/N] [--awfy] [-v] [NAME ...]

The solver gives every parameter, local, result, field and module variable of a program a set of types, and a
set must be an upper bound: a value of another type there, in any run, is a wrong program that nothing else
would notice. So for each program of tests/cases, tests/corpus, tests/vm/cases and tests/flow (programs without hints of the
shapes of are-we-fast-yet; --awfy: that suite itself, fetched as bench/awfy fetches it):

1. tests/flow/record.py runs it under CPython and notes the type of each name's values (`type(v).__name__`);
2. `SNAKEHEAD_FLOW_SHOW=1 snakehead check` prints the solver's sets by the same names;
3. no recorded type may be outside its set. `*` is a set that holds anything; a library's objects must be in
   such a set, or in one that has their class by name (`~BufferedReader`).

A recorded run sees fewer types than the solver allows, so this finds a flow that is not modelled, and never a set
that is too wide. A program that the solver does not solve (a name is computed, it has a host) or that CPython
does not run alone counts as neither.

Order: for the programs of tests/flow, the functions, classes and methods are shuffled (a class stays after its
bases), and the sets must be the same, name for name.

Width: a program of tests/flow may say what some of its sets are (`# holds: FUNCTION NAME = TYPES`), where the
solver is to tell apart what a plain solving would mix: the objects of a container class by the place that makes them.
"""
from __future__ import annotations

import argparse
import ast
import builtins
import itertools
import os
import random
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import shard

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
RECORD = HERE / "flow" / "record.py"
PY_ENV = {**os.environ, "PYTHONPATH": str(ROOT / "cpython-compat"), "PYTHONHASHSEED": "0"}
NOT_SOLVED = "flow: not solved"
# what CPython calls the things that give items one after the other, beside the names that end in "iterator"
ITERATORS = {"dict_keys", "dict_values", "dict_items", "enumerate", "zip", "map", "filter", "reversed", "generator",
             "~_grouper", "odict_keys", "odict_values", "odict_items", *("~" + n for n in dir(itertools) if isinstance(getattr(itertools, n), type)), *(n for n in dir(itertools) if isinstance(getattr(itertools, n), type))}


def read(text: str) -> dict[str, set[str]]:
    table: dict[str, set[str]] = {}
    for line in text.splitlines():
        key, _, types = line.partition("\t")
        table.setdefault(key, set()).update(t for t in types.split(",") if t)
    return table


def as_written(sets: dict[str, set[str]]) -> dict[str, set[str]]:
    """The sets by the names of the source: the compiler gives a decorated def f a name of its own, _decorated_f (a method m
    of C: _decorated_module_C_m), and its f is the decorator's wrapper copied for it, at the same line. The record's f is
    the def; what it has of a wrapper is under the wrapper's own name and line."""
    names: dict[tuple[str, str], set[str]] = {}   # (of the functions at a line of a file)
    for key in sets:
        kind, *rest = key.split(" ")
        if kind in "vru":
            names.setdefault((rest[0], rest[1]), set()).add(rest[2])
    source_name = {(*place, made): name for place, there in names.items() for made in there if made.startswith("_decorated_")
                   for name in there if name != made and made.endswith("_" + name)}
    copies = {(file, line, name) for (file, line, _), name in source_name.items()}
    written = {}
    for key, types in sets.items():
        kind, *rest = key.split(" ")
        function = tuple(rest[:3])
        if kind in "vru" and function in copies:
            continue
        if kind in "vru" and function in source_name:
            key = " ".join([kind, *rest[:2], source_name[function], *rest[3:]])
        written[key] = types
    return written


def outside(recorded: dict[str, set[str]], sets: dict[str, set[str]]) -> tuple[int, list[str]]:
    """How many names were compared, and the recorded types that are in no set."""
    reached = {" ".join(k.split(" ")[1:4]) for k in sets if k[0] in "vr"}
    unreached = {" ".join(k.split(" ")[1:4]) for k in sets if k[0] == "u"}
    unknown = {k.split(" ")[1] for k in sets if k[0] == "o"}   # (the classes that are not followed)
    bad: list[str] = []
    compared = 0
    for key, types in sorted(recorded.items()):
        kind, *rest = key.split(" ")
        if kind == "f" and (rest[0] in unknown or rest[1].startswith("__")):
            continue
        if kind in "vr" and " ".join(rest[:3]) not in reached:
            # (a function that the compiler does not have is one it wrote into others: a decorator)
            if " ".join(rest[:3]) in unreached:
                bad.append(f"{key}: it ran, and the solver does not reach it")
            continue
        have = sets.get(key)
        if have is None:
            if kind in "vg":
                continue   # (a variable of the function around it, which CPython shows in the inner one; a name an import binds)
            have = set()
        if kind == "v" and " ".join([kind, *rest[:3], "_snk_cell_" + rest[3]]) in sets:
            continue   # (a parameter that a generator inside stores too: a cell has it, of which the solver knows nothing)
        compared += 1
        if kind == "f":
            have = have | sets.get("w " + rest[1], set())
            # (a name that setattr() computes: by what it begins with)
            for i in range(len(rest[1]) + 1):
                have = have | sets.get(f"f {rest[0]} *{rest[1][:i]}", set())
        if "*" in have:
            continue
        if "<iterator>" in have:
            have = have | ITERATORS | {t for t in types if t.endswith("iterator")}
        if "library_function" in have:
            # (in CPython's library it may be a class, itertools.islice, or a method of an object that the module keeps, random.choice)
            have = have | {"function", "builtin_function_or_method", "method", "type"}
        if "function" in have:
            have = have | {"~_lru_cache_wrapper"}
        exceptions = {h[1:] for h in have if h.startswith("!")}
        if exceptions:
            # (a built-in exception stands for those below it too, and for a library's, which have a name of their own here)
            have = have | {t for t in types if t.startswith("~") or any(issubclass(getattr(builtins, t, int), getattr(builtins, e)) for e in exceptions)}
        if "list" in have:
            have = have | {"~StackSummary"}   # (traceback's, a list)
        if "set" in have:
            have = have | {"frozenset"}
        # (the objects of collections that the solver follows: a library's classes to the record)
        have = have | {"~" + h for h in have & {"Counter", "defaultdict", "OrderedDict", "deque"}}
        # (an object of a standard module's class: one of CPython's has the name of the class there, or as its C code writes it, `lock`)
        known = {library(h) for h in have if h.startswith("~")}
        if "textiobase" in known:
            known.add("textiowrapper")
        if known & {"bufferedrandom", "namedbinaryfile", "namedtextfile"}:
            known.add("temporaryfilewrapper")   # (tempfile's)
        for t in sorted(t for t in types - have if library(t) not in known):
            bad.append(f"{key}: {t.lstrip('~')} is not in {{{', '.join(sorted(have))}}}")
    return compared, bad


# (CPython's name of the objects of a class that has another here, or of one below it)
CPYTHONS = {"sslsocket": "socket", "posixpath": "path", "windowspath": "path", "hashxof": "hash", "blake2b": "hash", "blake2s": "hash"}


def library(name: str) -> str:
    name = name.lstrip("~_").lower()
    return CPYTHONS.get(name, name)


def solved(snakehead: Path, path: Path, tmp: str) -> dict[str, set[str]] | str:
    """The solver's sets, or why there are none."""
    r = subprocess.run([snakehead, "check", path], capture_output=True, text=True, errors="replace", cwd=tmp, timeout=120,
                       env={**os.environ, "SNAKEHEAD_FLOW_SHOW": "1"})
    if NOT_SOLVED in r.stderr:
        return "not solved"
    if r.returncode != 0 or "flow:" not in r.stderr:
        last = (r.stderr.strip().splitlines() or ["?"])[-1]
        return "does not compile" if "error:" in last else "FAIL the solver ended with: " + last[:300]
    # (the second class A of a file is the solver's A$1, whose objects CPython calls A too)
    return {key: {re.sub(r"\$\d+$", "", t) for t in types} for key, types in read(r.stdout).items()}


def check(snakehead: Path, path: Path, tmp: str) -> tuple[str, int, list[str]]:
    try:
        sets = solved(snakehead, path, tmp)
    except subprocess.TimeoutExpired:
        return "FAIL", 0, ["the solver took more than 120 s"]
    if isinstance(sets, str):
        return ("FAIL", 0, [sets[5:]]) if sets.startswith("FAIL") else (sets, 0, [])
    out = Path(tmp) / ("_".join(path.with_suffix("").parts[-3:]) + ".rec")
    try:
        subprocess.run([sys.executable, RECORD, out, path], capture_output=True, timeout=60, env=PY_ENV, cwd=tmp, stdin=subprocess.DEVNULL)
    except subprocess.TimeoutExpired:
        return "not recorded", 0, []
    if not out.exists():
        return "not recorded", 0, []
    compared, bad = outside(read(out.read_text(encoding="utf-8")), as_written(sets))
    return ("FAIL" if bad else "ok"), compared, bad


def shuffled(source: str, seed: int) -> str:
    """The program with its functions, classes and methods in another order; a class after its bases."""
    rng = random.Random(seed)
    tree = ast.parse(source)

    def mix(body: list[ast.stmt]) -> list[ast.stmt]:
        places = [i for i, s in enumerate(body) if isinstance(s, (ast.FunctionDef, ast.ClassDef))]
        defs = [body[i] for i in places]
        rng.shuffle(defs)
        done: list[ast.stmt] = []
        names: set[str] = set()
        while defs:   # (a class whose bases are still to come waits for them)
            for d in defs:
                bases = {b.id for b in d.bases if isinstance(b, ast.Name)} if isinstance(d, ast.ClassDef) else set()
                if not (bases & {x.name for x in defs if x is not d and isinstance(x, ast.ClassDef)}) or bases <= names:
                    done.append(d)
                    names.add(d.name)
                    defs.remove(d)
                    break
            else:
                done.extend(defs)
                defs = []
        out = list(body)
        for i, d in zip(places, done, strict=True):
            if isinstance(d, ast.ClassDef):
                d.body = mix(d.body)
            out[i] = d
        return out

    tree.body = mix(tree.body)
    # (the marker, which is no part of the tree: with SNAKEHEAD_FLOW_LATE=1 only dynamic code has a load for the solver)
    return ("# snakehead: mode=python\n" if "# snakehead: mode=python" in source else "") + ast.unparse(tree) + "\n"


def without_lines(sets: dict[str, set[str]]) -> dict[str, set[str]]:
    """The sets by their names alone: a function's line is another in the shuffled program."""
    out: dict[str, set[str]] = {}
    for key, types in sets.items():
        parts = key.split(" ")
        if parts[0] in "vru":
            parts = [parts[0], *parts[3:]]
        elif parts[0] == "g":
            parts = [parts[0], parts[2]]
        out.setdefault(" ".join(parts), set()).update(types)
    return out


def order(snakehead: Path, path: Path, tmp: str) -> list[str]:
    first = solved(snakehead, path, tmp)
    if isinstance(first, str):
        return [f"the program itself: {first}"]
    bad: list[str] = []
    for seed in (1, 2, 3):
        other = Path(tmp) / f"order{seed}" / path.name
        other.parent.mkdir(exist_ok=True)
        other.write_text(shuffled(path.read_text(encoding="utf-8"), seed), encoding="utf-8")
        second = solved(snakehead, other, tmp)
        if isinstance(second, str):
            bad.append(f"shuffled with seed {seed}: {second}")
            continue
        a, b = without_lines(first), without_lines(second)
        for key in sorted(set(a) | set(b)):
            if a.get(key, set()) != b.get(key, set()):
                bad.append(f"shuffled with seed {seed}: {key}: {{{', '.join(sorted(a.get(key, set())))}}} becomes {{{', '.join(sorted(b.get(key, set())))}}}")
    return bad


def holds(snakehead: Path, path: Path, tmp: str) -> list[str]:
    """The sets that a program of tests/flow says it has (`# holds: FUNCTION NAME = TYPES`, or CLASS FIELD), and has not."""
    wanted = [line[9:].split(" = ") for line in path.read_text(encoding="utf-8").splitlines() if line.startswith("# holds: ")]
    if not wanted:
        return []
    sets = solved(snakehead, path, tmp)
    if isinstance(sets, str):
        return [sets]
    by_name = {" ".join(k.split(" ")[-2:]): v for k, v in sets.items() if k[0] in "vf"}
    return [f"{name}: {','.join(sorted(by_name.get(name, set()))) or 'nothing'}, not {types}"
            for name, types in wanted if by_name.get(name) != set(types.split(","))]


def awfy(tmp: str) -> list[tuple[Path, list[str]]]:
    """The programs of are-we-fast-yet with the arguments of one small run, as copies whose run.py imports the program."""
    sys.path.insert(0, str(ROOT / "bench"))
    sys.path.insert(0, str(ROOT / "bench" / "awfy"))
    import measure   # noqa: PLC0415

    suite = measure.Suite({})
    return [(suite.copy(name, False, Path(tmp) / "awfy" / name), [name, "1", "10" if name == "CD" else "1"]) for name in measure.PROGRAMS]


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("-j", "--jobs", type=int, default=os.cpu_count() or 1)
    ap.add_argument("--shard", type=shard.parse, default=shard.Shard())
    ap.add_argument("--awfy", action="store_true", help="also the programs of are-we-fast-yet (fetched)")
    ap.add_argument("-v", "--verbose", action="store_true", help="tell the programs that are not compared, and why")
    ap.add_argument("names", nargs="*")
    a = ap.parse_args()
    shapes = sorted((HERE / "flow").glob("shape_*.py"))
    paths = [*shapes, *sorted((HERE / "cases").glob("*.py")), *sorted((HERE / "corpus").glob("*.py")), *sorted((HERE / "vm" / "cases").glob("*.py"))]
    paths = [p for p in paths if not a.names or p.name in a.names or p.stem in a.names]
    paths = a.shard.of(paths) if not a.names else paths
    failed = 0
    with tempfile.TemporaryDirectory() as tmp:
        with ThreadPoolExecutor(a.jobs) as pool:
            results = list(pool.map(lambda p: check(a.snakehead, p, tmp), paths))
            orders = list(pool.map(lambda p: order(a.snakehead, p, tmp), [p for p in paths if p in shapes]))
            held = list(pool.map(lambda p: holds(a.snakehead, p, tmp), [p for p in paths if p in shapes]))
        counts: dict[str, int] = {}
        names = 0
        for path, (state, compared, bad) in zip(paths, results, strict=True):
            counts[state] = counts.get(state, 0) + 1
            names += compared
            if state == "FAIL":
                failed += 1
                print(f"FAIL {path.relative_to(ROOT)}:")
                for line in bad[:12]:
                    print(f"    {line}")
            elif a.verbose and state != "ok":
                print(f"{path.relative_to(ROOT)}: {state}")
        for path, bad in zip([p for p in paths if p in shapes], orders, strict=True):
            if bad:
                failed += 1
                print(f"FAIL {path.relative_to(ROOT)}, the order of its definitions:")
                for line in bad[:12]:
                    print(f"    {line}")
        for path, bad in zip([p for p in paths if p in shapes], held, strict=True):
            if bad:
                failed += 1
                print(f"FAIL {path.relative_to(ROOT)}, the sets it says it has:")
                for line in bad[:12]:
                    print(f"    {line}")
        if a.awfy:
            for path, arguments in awfy(tmp):
                name = arguments[0]
                sets = solved(a.snakehead, path, tmp)
                out = Path(tmp) / f"awfy_{name}.rec"
                subprocess.run([sys.executable, RECORD, out, path, *arguments], capture_output=True, timeout=300, env=PY_ENV, cwd=tmp)
                if isinstance(sets, str) or not out.exists():
                    failed += 1
                    print(f"FAIL are-we-fast-yet, {name}: {sets if isinstance(sets, str) else 'not recorded'}")
                    continue
                compared, bad = outside(read(out.read_text(encoding="utf-8")), as_written(sets))
                names += compared
                counts["ok" if not bad else "FAIL"] = counts.get("ok" if not bad else "FAIL", 0) + 1
                if bad:
                    failed += 1
                    print(f"FAIL are-we-fast-yet, {name}:")
                    for line in bad[:12]:
                        print(f"    {line}")
    others = ", ".join(f"{n} {k}" for k, n in sorted(counts.items()) if k not in ("ok", "FAIL"))
    print(f"{counts.get('ok', 0)} programs: no type that CPython has is outside its set ({names} names); {failed} fail; {others}")
    return 1 if failed or not counts.get("ok") else 0


if __name__ == "__main__":
    sys.exit(main())
