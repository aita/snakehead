# SPDX-License-Identifier: MIT
"""The programs without hints that lose every type for one error.

Dynamic code is checked first with types for its names. An error there takes the types of the names it is about, and of
more where that does not help; at the end every name of the program is an Any, and the program is as slow as code can
be, with no word said. This lists the programs of tests/corpus_test.py to which that happens, each with the first error
that no Any of some names answered, and with --suites those of bench/awfy, bench/pyperformance and bench/duum (fetched at the first run).

    python tests/types_lost.py [--suites] [--only TEXT] [--snakehead PATH]

The programs with 9 names of 10 as Anys and no such error are named below the tables, and so are those that the flow of types
(docs/design/flow-types.md) says nothing of, each with what is in its way.
tests/checks_test.py holds the corpus's list to tests/checks/types_lost.txt. `snakehead check --pedantic` says the same of
one program, and what each name's type was lost for.
"""
from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SNAKEHEAD = ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"
MARK = re.compile(r"^#\s*snakehead:.*\bmode=python\b", re.M)


@dataclass
class Found:
    name: str
    status: int            # of `snakehead check`
    names: int = 0         # without hints
    anys: int = 0
    lost: str = ""         # the error that made every name an Any; "" where some kept a type
    text: str = ""         # what check printed, where it failed
    open: str = ""         # why the flow of types says nothing of the program (docs/design/flow-types.md, 4); "" where it is solved, or an ordinary one


def corpus() -> list[tuple[str, Path, list[str]]]:
    """The corpus's programs with the line `# snakehead: mode=python` in their first module, each file once."""
    sys.path.insert(0, str(ROOT / "tests"))
    import corpus_test

    out: dict[Path, tuple[str, Path, list[str]]] = {}
    for program in corpus_test.PROGRAMS:
        path = ROOT / program[1]
        if path.is_file() and MARK.search(path.read_text(encoding="utf-8")[:2000]):
            out.setdefault(path, (program[0], path, []))
    for path in sorted((ROOT / "tests" / "vm" / "cases").glob("*.py")):
        if MARK.search(path.read_text(encoding="utf-8")[:2000]):
            out.setdefault(path, (f"vm_{path.stem}", path, []))
    return sorted(out.values())


def suites() -> list[tuple[str, Path, list[str]]]:
    """The programs of the three suites, as their scripts build them."""
    import importlib.util

    sys.path[:0] = [str(ROOT / "bench"), str(ROOT / "bench" / "awfy")]

    def script(name: str):  # type: ignore[no-untyped-def]
        spec = importlib.util.spec_from_file_location(f"measure_{name}", ROOT / "bench" / name / "measure.py")
        assert spec is not None and spec.loader is not None
        module = importlib.util.module_from_spec(spec)
        sys.modules[spec.name] = module
        spec.loader.exec_module(module)
        return module
    awfy, pyperformance, duum = script("awfy"), script("pyperformance"), script("duum")
    suite = awfy.Suite({})
    out = [(f"awfy {n}", suite.copy(n, False, awfy.OUT / "source" / "lost" / n), ["--mode=python"]) for n in awfy.PROGRAMS]
    (pyperformance.OUT / "source").mkdir(parents=True, exist_ok=True)
    out += [(f"pyperformance {n}", pyperformance.source(n), ["--mode=python"]) for n in pyperformance.PROGRAMS]
    return [*out, ("duum", duum.program()[0], ["--mode=python"])]


def look(snakehead: Path, program: tuple[str, Path, list[str]]) -> Found:
    name, path, options = program
    r = subprocess.run([str(snakehead), "check", "-X", "no-ast-compare", "--report=types", *options, path.name],
                       capture_output=True, text=True, encoding="utf-8", errors="replace", cwd=path.parent,
                       env={**os.environ, "SNAKEHEAD_DYNAMIC_WHY": "1"})
    # (of the last order that the compiler loaded it in: the one with the solver first is given up where it loses them)
    # (a wrong hint is found with every name an Any, and dropped: the types are back in the next round)
    lost = re.search(r"^every name an Any, for: (.*)$(?!\n\d+ \S+: a hint dropped)", re.split("flow first: given up|once more with the hints of|the hints stay as they are written|once more without the hints of fields", r.stderr)[-1], re.M)
    counts = [(int(a), int(b)) for a, b in re.findall(r": (\d+) names without hints: (\d+) are Any", r.stdout + r.stderr)]
    why = lost[1] if lost else ""
    if why == "(no name to add)":   # (the last error that no name answered)
        before = re.findall(r"^\d+ (\S+:\d+:\d+): Anys, for: (.*)$", r.stderr[:lost.start()] if lost else "", re.M)
        why = f"{before[-1][0]}: {before[-1][1]}" if before else why
    why = re.sub(r"\S*[/\\](?=[^/\\\s:]+\.py:)", "", why)
    unsolved = re.findall(r"^flow: not solved[:,] (?:\S+\.py:(?:\d+: )?)?\s*(.*)$", r.stderr, re.M)
    return Found(name, r.returncode, sum(a for a, _ in counts), sum(b for _, b in counts), why,
                 "" if r.returncode == 0 else (r.stdout + r.stderr).strip()[-300:], unsolved[-1] if unsolved else "")


def look_all(snakehead: Path, programs: list[tuple[str, Path, list[str]]]) -> list[Found]:
    with ThreadPoolExecutor(os.cpu_count()) as pool:
        return list(pool.map(lambda p: look(snakehead, p), programs))


def kind(why: str) -> str:
    """An error without its place and the types and names in it."""
    why = re.sub(r"^\S+:\d+:\d+: ", "", why)
    why = re.sub(r"(no one type) \(.*?\): .*", r"\1", why)
    why = re.sub(r"(only) .* (was seen)", r"\1 T \2", why)
    why = re.sub(r"^(an?|a function of|printing an?) \S.*? (made into an Any|is not supported yet)", r"\1 T \2", why)
    return re.sub(r"(unknown function) \S+", r"\1 f", why)


def report(found: list[Found]) -> str:
    """What tests/checks/types_lost.txt holds: no counts of names, which any change of a program moves."""
    lost = [f for f in found if f.lost and f.status == 0]
    unsolved = [f for f in found if f.open and f.status == 0]
    return (f"{len(lost)} programs lose every type\n" + "".join(f"{f.name}: {kind(f.lost)}\n" for f in lost)
            + f"{len(unsolved)} programs whose types are not followed from place to place\n" + "".join(f"{f.name}: {f.open}\n" for f in unsolved))


def main() -> int:
    ap = argparse.ArgumentParser(description=(__doc__ or "").split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=SNAKEHEAD)
    ap.add_argument("--suites", action="store_true", help="the benchmark suites' programs too")
    ap.add_argument("--only", help="only programs whose name holds this")
    a = ap.parse_args()
    programs = [p for p in corpus() + (suites() if a.suites else []) if a.only is None or a.only in p[0]]
    found = look_all(a.snakehead.resolve(), programs)
    lost = [f for f in found if f.lost and f.status == 0]
    print(f"{len(found)} programs without hints, {len(lost)} lose every type for one error\n")
    print("| program | names | Anys | the error |\n|---|---:|---:|---|")
    for f in lost:
        print(f"| {f.name} | {f.names} | {f.anys} | {f.lost.replace('|', chr(92) + '|')} |")
    print("\n| how many | error |\n|---:|---|")
    for why, n in Counter(kind(f.lost) for f in lost).most_common():
        print(f"| {n} | {why.replace('|', chr(92) + '|')} |")
    unsolved = [f for f in found if f.open and f.status == 0]
    if unsolved:
        print(f"\n{len(unsolved)} whose types are not followed from place to place:\n")
        print("".join(f"- {f.name}: {f.open}\n" for f in unsolved), end="")
    nearly = [f for f in found if f.status == 0 and not f.lost and f.names >= 10 and f.anys * 10 >= f.names * 9]
    if nearly:
        print("\nNearly every name an Any, by several errors: " + ", ".join(f"{f.name} ({f.anys} of {f.names})" for f in nearly))
    refused = [f for f in found if f.status != 0]
    if refused:
        print("\nNot compiled: " + ", ".join(f.name for f in refused))
    return 0


if __name__ == "__main__":
    sys.exit(main())
