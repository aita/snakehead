# SPDX-License-Identifier: MIT
"""The ports of the whole-program analyses after the checker (compiler/python/semantic/unset.py: the fields that may be read before they are
set; levels.py: side-effect levels; small.py: the functions to inline; escape.py: which objects live in a frame;
instances.py: generic functions whose instances have no end; cpp_shape.py and cpp_place.py: how an expression's C++ is written
and where a local is declared; field_ranges.py: the int fields that hold small ints alone; restrictions.py: what the lowering cannot write; names.py: C++ names;
allocations.py and claims.py: what allocates and what @noalloc and @noraise would say) against the compiler's (compiler/ocaml/src/semantic/), on the HIR of
the test programs. No program that compiles has instances without an end, so instances.py is asked about documents
whose generic calls are changed at random: another generic function, other type arguments
(compiler/ocaml/tests/analyses/analyses.ml and compiler/python/print_analyses.py write the answers).

    python tests/analyses_test.py                # the port under CPython
    python tests/analyses_test.py --compiled     # and compiled by Snakehead (the release profile)
"""
from __future__ import annotations

import argparse
import itertools
import json
import keyword
import os
import random
import re
import subprocess
import sys
import tempfile
from collections import Counter
from collections.abc import Iterator
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parent.parent


def generic_calls(node: Any, out: list[Any]) -> None:
    """The nodes that name a generic function or method with its type arguments."""
    todo = [node]
    while todo:
        x = todo.pop()
        if isinstance(x, dict):
            if x.get("k") in ("generic", "generic_ref", "generic_method"):
                out.append(x)
            todo.extend(x.values())
        elif isinstance(x, list):
            todo.extend(x)


def changed(path: Path, count: int) -> list[Path]:
    """Documents with this one's generic calls changed."""
    size = path.stat().st_size
    if size > 2_000_000:
        return []  # (each is read again for each change)
    doc = json.loads(path.read_text(encoding="utf-8"))
    calls: list[Any] = []
    generic_calls(doc, calls)
    if not calls:
        return []
    rng = random.Random(path.name)
    functions = [i for i, f in enumerate(doc["functions"]) if f["type_params"]]
    # (the types that are or hold a type parameter more often than the others)
    holding = [i for i, t in enumerate(doc["types"]) if t["k"] == "type_var"]
    holding += [i for i, t in enumerate(doc["types"]) if any(t.get(k) in holding for k in ("item", "key", "value", "result"))]
    was = [(c.get("function"), c["type_args"]) for c in calls]
    out = []
    for n in range(8 * count if size < 200_000 else count):
        for c, (function, args) in zip(calls, was):
            if function is not None:
                c["function"] = rng.choice(functions) if rng.random() < 0.5 else function
                arity = len(doc["functions"][c["function"]]["type_params"])
            else:
                arity = len(args)
            c["type_args"] = [rng.choice(holding) if holding and rng.random() < 0.6 else rng.randrange(len(doc["types"])) for _ in range(arity)]
        to = path.with_suffix(f".{n}.changed")
        to.write_text(json.dumps(doc, ensure_ascii=False), encoding="utf-8")
        out.append(to)
    return out


def renumbered(x: Any, ids: Iterator[int]) -> Any:
    """A copy of a statement with ids of its own, as every statement of a program has."""
    if isinstance(x, dict):
        copy = {k: renumbered(v, ids) for k, v in x.items()}
        return copy | {"id": next(ids)} if "k" in x and "id" in x and "loc" in x else copy
    return [renumbered(v, ids) for v in x] if isinstance(x, list) else x


def moved(path: Path, count: int) -> list[Path]:
    """Documents with some of this one's statements in other blocks too, and expressions in the place of others of their
    type (none with a comprehension: one inside another is walked twice as often)."""
    if path.stat().st_size > 400_000:
        return []
    text = path.read_text(encoding="utf-8")
    out = []
    for n in range(count):
        rng = random.Random(f"{path.name} {n}")
        doc = json.loads(text)
        ids = itertools.count(1_000_000)
        exprs: dict[int, list[Any]] = {}
        blocks: list[list[Any]] = []
        todo = [row["body"] for table in ("functions", "methods") for row in doc[table]]
        while todo:
            x = todo.pop()
            if isinstance(x, dict) and x.get("k") != "comp":
                if "k" in x and "loc" in x and isinstance(x.get("type"), int):
                    exprs.setdefault(x["type"], []).append(x)
                todo.extend(x.values())
            elif isinstance(x, list):
                if x and all(isinstance(v, dict) and "id" in v and "loc" in v for v in x):
                    blocks.append(x)
                todo.extend(x)
        if len(blocks) < 2 or not exprs:
            return out
        for _ in range(4):
            into, statement = rng.choice(blocks), json.dumps(rng.choice(rng.choice(blocks)))
            if '"comp"' not in statement and len(statement) < 20_000:
                into.insert(rng.randrange(len(into) + 1), renumbered(json.loads(statement), ids))
            same = rng.choice(list(exprs.values()))
            old, new = rng.choice(same), json.dumps(rng.choice(same))
            if '"comp"' not in new and '"comp"' not in json.dumps(old):
                old.clear()
                old.update(json.loads(new))
        to = path.with_suffix(f".{n}.moved")
        to.write_text(json.dumps(doc, ensure_ascii=False), encoding="utf-8")
        out.append(to)
    return out


def named(path: Path, count: int) -> list[Path]:
    """Documents where definitions of any module may be private, or have the C++ name of another."""
    if path.stat().st_size > 400_000:
        return []
    doc = json.loads(path.read_text(encoding="utf-8"))
    tables = {"function": ("function", "functions"), "class": ("class", "classes"), "enum": ("enum", "enums"), "const": ("const", "constants")}
    out = []
    for n in range(count):
        rng = random.Random(f"{path.name} {n}")
        for m in doc["modules"]:
            defined = [doc[tables[x["k"]][1]][x[tables[x["k"]][0]]]["name"] for x in m["items"]]
            m["private_names"] = [name for name in defined if rng.random() < 0.1]
            functions = [doc["functions"][x["function"]] for x in m["items"] if x["k"] == "function"]
            if functions and rng.random() < 0.3:
                rng.choice(functions)["cpp_name"] = rng.choice(defined)
        to = path.with_suffix(f".{n}.named")
        to.write_text(json.dumps(doc, ensure_ascii=False), encoding="utf-8")
        out.append(to)
    return out


def some_names() -> list[str]:
    """The C++ keywords and macros the compiler knows, with underscores around them, and random names of what the rules look at."""
    semantic = ROOT / "compiler" / "ocaml" / "src" / "semantic"
    listed = re.findall(r'"(\w+)"', (semantic / "names.ml").read_text(encoding="utf-8")) + re.findall(r'^  "(.*)";$', (semantic / "c_macros.ml").read_text(encoding="utf-8"), re.M)
    rng = random.Random(1)
    out = {f"{a}{n}{b}": True for n in listed for a, b in [("", ""), (rng.choice(["_", "__"]), rng.choice(["", "_", "__"])), ("", "_")]}
    parts = ["_", "_", "__", "Z", "Zu", "ZZ", "a", "A", "x1", "int", "class", "init", "repr", "snk_", "snk_h_", "snk_u_", "é", "名"]
    begins = ["", "", "", "$", "$ov", "$held", "$bound_value", "$walrus"]
    for _ in range(40_000):
        out[rng.choice(begins) + "".join(rng.choices(parts, k=rng.randrange(1, 7)))] = True
    return [n for n in out if not keyword.iskeyword(n)]


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    build = ROOT / "_build" / "default" / "compiler" / "ocaml"
    ap.add_argument("--snakehead", type=Path, default=build / "src" / "cli" / "main.exe")
    ap.add_argument("--analyses", type=Path, default=build / "tests" / "analyses" / "analyses.exe")
    ap.add_argument("--compiled", action="store_true", help="the port compiled by Snakehead as well")
    ap.add_argument("--changed", type=int, default=5, metavar="N", help="how many changed documents of each program with generic calls (eight times as many of a small one)")
    args = ap.parse_args()
    env = {**os.environ, "PYTHONPATH": str(ROOT / "cpython-compat")}
    port = str(ROOT / "compiler" / "python" / "print_analyses.py")
    sides = {"ocaml": [str(args.analyses)], "cpython": [sys.executable, port]}
    if args.compiled:
        r = subprocess.run([str(args.snakehead), "build", "--release", '--config=lints.cpython-may-diff="off"', "--build-dir", str(ROOT / "build" / "compiler" / "python"), port],
                           capture_output=True, text=True, cwd=ROOT)
        if r.returncode != 0:
            print(f"FAIL snakehead build: {r.stdout}{r.stderr}")
            return 1
        sides["compiled"] = [str(ROOT / r.stdout.splitlines()[-1])]

    ok = True
    parts = os.cpu_count() or 1
    with tempfile.TemporaryDirectory() as tmp:
        out = Path(tmp)
        tests = ROOT / "tests"
        programs = [p for d in ("cases", "escapes", "ranges", "ffi", "warnings") for p in sorted((tests / d).glob("*.py"))]
        programs += [tests / "analyses" / "leaves.py", *sorted(p for p in (tests / "hosts").glob("*/*.py") if not p.name.endswith(".stubgen.py")), *(ROOT / "compiler" / "python" / f"{n}.py" for n in ("run_vmgen", "print_passes", "print_analyses"))]

        def hir(p: Path) -> Path | None:
            to = out / f"{p.parent.name}.{p.stem}.json"
            r = subprocess.run([str(args.snakehead), "emit", "hir", "-X", "no-relations", '--config=lints.cpython-may-diff="off"', str(p), "-o", str(to)], capture_output=True, text=True)
            return to if r.returncode == 0 else None

        with ThreadPoolExecutor(os.cpu_count()) as pool:
            written = [p for p in pool.map(hir, programs) if p is not None]
        others = [q for p in written for q in changed(p, args.changed)]
        print(f"{len(written)} of {len(programs)} programs, {len(others)} documents with their generic calls changed")
        # the programs the analyses reject, as they were then
        rejects = [(p, out / f"reject.{i}.json") for i, p in enumerate(sorted((tests / "rejects").rglob("*.py")))]
        (out / "rejects").write_text("".join(f"{p} {q}\n" for p, q in rejects), encoding="utf-8")
        r = subprocess.run([str(args.analyses), "--rejected", str(out / "rejects")], capture_output=True, text=True, cwd=ROOT)
        rejected = [q for _, q in rejects if q.exists()]
        shuffled = [q for p in written + rejected for q in moved(p, 2)]
        print(f"{len(rejected)} programs the analyses reject, {len(shuffled)} documents with statements and expressions moved")
        ok &= r.returncode == 0 and len(written) > 0 and len(others) > 0 and len(rejected) > 0
        renamed = [q for p in written for q in named(p, 1)]
        names = out / "names"
        names.write_text("".join(f"{n}\n" for n in some_names()), encoding="utf-8")
        for what, docs in (([], written), (["--instances"], written + others), (["--restrictions"], written + rejected + shuffled + renamed), (["--claims"], written + rejected + shuffled[::2]), (["--names"], [names])):
            for side, cmd in sides.items():
                def part(k: int, cmd: list[str] = [*cmd, *what], docs: list[Path] = docs, side: str = side) -> str:
                    jobs = out / f"list.{k}"
                    jobs.write_text("".join(f"{p} {p}.{side}\n" for p in docs[k::parts]), encoding="utf-8")
                    r = subprocess.run([*cmd, str(jobs)], capture_output=True, text=True, env=env)
                    return "" if r.returncode == 0 else f"FAIL {side}: {r.stdout[-1000:]}{r.stderr[-3000:]}"

                with ThreadPoolExecutor(parts) as pool:
                    failed = "".join(pool.map(part, range(parts)))
                if failed:
                    print(failed)
                    return 1
                texts = [Path(f"{p}.{side}").read_text(encoding="utf-8").splitlines() for p in docs]
                if side == "ocaml":
                    wants = texts
                    kinds = Counter(line.split()[0] for want in wants for line in want if not line.startswith(" "))
                    if what == ["--names"]:
                        kinds = Counter({"names": len(wants[0]), "C++ names": len({line.split()[0] for line in wants[0]})})
                        ok &= kinds["names"] == kinds["C++ names"]  # (one to one)
                    elif what == ["--claims"]:
                        kinds = Counter(f"{line.split()[0]} {'fine' if line.endswith((': fine', ' -')) else 'broken'}" for want in wants for line in want if line.startswith(("no", "text")))
                    elif what == ["--restrictions"]:
                        kinds = Counter("fine" if line.endswith(": fine") else "rejected" for want in wants for line in want)
                    elif what:
                        kinds = Counter("an end" if want[0] == "an end" else "no end" for want in wants)
                        kinds += Counter("keys fine" if want[1] == "keys fine" else "keys rejected" for want in wants)
                    print(", ".join(f"{n} {kind}" for kind, n in kinds.most_common()))
                    continue
                same = differ = 0
                for p, want, got in zip(docs, wants, texts):
                    if what == ["--claims"] and len(want) == 1 and not want[0].startswith("claims: ") and (p.suffix == ".moved" or p in rejected):
                        continue   # (Defassign's error, before the claims: a read moved to where no program has it, a reject of dynamic code)
                    wrong = [i for i in range(max(len(want), len(got))) if want[i:i + 1] != got[i:i + 1]]
                    same += len(want) - len(wrong)
                    differ += len(wrong)
                    for i in wrong[:5]:
                        print(f"FAIL {side}, {p.name}:\n  want {want[i:i + 1]}\n  got  {got[i:i + 1]}")
                print(f"{side}, {what[0][2:] if what else 'analyses'}: {same} lines the same, {differ} differ")
                ok &= differ == 0
    print("analyses: the same answers" if ok else "analyses: FAILED")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
