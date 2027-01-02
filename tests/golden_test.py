# SPDX-License-Identifier: MIT
"""Golden C++ (specification 8): the generated files for small programs that
each exercise one part of the lowering (tests/cases: integers, evaluation order,
errors, generators, classes, locals, visibility), the host API tests and the programs
of several modules (tests/modules: a .cppm for each module, with --cxx-modules), with
their effects reports (snakehead check --report=effects), checked in so that a change to
the compiler shows as a diff in review, with the C++20 module form (--cxx-modules). A few programs
are also kept in the header form (the default: a header and a source per module), in
tests/golden/headers/.

    python tests/golden_test.py            # compare
    python tests/golden_test.py --update   # rewrite tests/golden/

Each generated C++ file is also checked for identifiers C++ reserves ([lex.name]: "__"
anywhere, an underscore and a capital at the start), which the generated code never uses
(the compilers' own macros it tests, IMPLEMENTATION_NAMES, are allowed).
"""
from __future__ import annotations

import argparse
import difflib
import os
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ProcessPoolExecutor
from itertools import repeat
from pathlib import Path

import shard

ROOT = Path(__file__).resolve().parent.parent
GOLDEN = ROOT / "tests" / "golden"

# (std_unicodedata: 1.4 MB of tables)
PROGRAMS = ([f"tests/cases/{p.name}" for p in sorted((ROOT / "tests" / "cases").glob("*.py")) if p.stem != "std_unicodedata"]
            + ["tests/hosts/reentry/reentry.py", "tests/hosts/counter/tally.py", "tests/hosts/counter/report.py",
               "tests/hosts/tree/forest.py", "tests/hosts/regions/regions.py", "tests/hosts/tasks/tasks.py",
               "tests/modules/zoo/zoo.py", "tests/modules/arcade/arcade", "tests/modules/kinds/kinds.py", "tests/modules/finder/finder.py", "tests/modules/decorated/decorated.py", "tests/modules/decorplaces/decorplaces.py", "tests/modules/methmain/methmain.py", "tests/modules/cachemain/cachemain.py",
               "tests/modules/shelf/shelf.py", "tests/modules/skipped/skipped.py",
               "tests/modules/cycles/cycles.py", "tests/modules/tables/tables.py", "tests/modules/initorder/initorder.py",
               "tests/modules/reservednames/reservednames.py", "tests/modules/macromod/macromod.py", "tests/modules/toplevel/toplevel.py", "tests/modules/globals/globals.py", "tests/modules/tryimport/tryimport.py", "tests/modules/dyntyped/dyntyped.py", "tests/modules/dynprop/dynprop.py", "tests/modules/dynoverride/dynoverride.py",
               "tests/modules/typechecking/tcheck_main.py", "tests/modules/constrained/constrained.py",
               "tests/modules/mainpkg/launch", "tests/cycles/plain/plain.py", "tests/cycles/cyclepkg/cyclepkg",
               # the checks of reads of a module still initialising, and a variable copied by
               # `from m import x` in a cycle (PR 4c)
               "tests/cycles/pkgcycle/pkgcycle.py", "tests/cycles/copied/copied.py"])

# the header form: a program with classes, a generator and default arguments, one of
# several modules, and one with module variables
HEADER_PROGRAMS = ["tests/cases/mixed.py", "tests/modules/zoo/zoo.py", "tests/modules/tables/tables.py", "tests/cycles/plain/plain.py",
                   # (host classes as containers and with operators, *args of a host's functions)
                   "tests/hosts/pads/players.py", "tests/hosts/vectors/motion.py", "tests/hosts/controls/presses.py"]


# the implementation's own names the generated code may test or call (predefined macros)
IMPLEMENTATION_NAMES = {"__GNUC__", "__clang__", "__cplusplus", "__has_include", "__has_feature", "__attribute__",
                        "__declspec", "__FILE__", "__LINE__", "__VA_ARGS__", "__EMSCRIPTEN__", "_MSC_VER", "_WIN32"}
CPP_SUFFIXES = (".cppm", ".cpp", ".hpp", ".h")
TOKEN = re.compile(r"""//[^\n]*|/\*.*?\*/|"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*'|[A-Za-z_$][A-Za-z_0-9$]*""", re.S)


def reserved_identifiers(text: str) -> set[str]:
    """The identifiers of C++ text (comments and literals skipped) that C++ reserves, and any
    holding a '$' (no identifier character of standard C++: a checker's hidden name leaked)."""
    found = set()
    for m in TOKEN.finditer(text):
        t = m.group(0)
        if t[0] in "/\"'" or t in IMPLEMENTATION_NAMES or t.startswith("__builtin_"):
            continue
        if "__" in t or "$" in t or (len(t) > 1 and t[0] == "_" and t[1].isupper()):
            found.add(t)
    return found


def golden_path(golden_dir: Path, program: str, name: str) -> Path:
    """Where a generated file is kept: a standard module's (stdlib/) under the program's name in
    stdlib/, since each program reaches other parts of it."""
    stem = name.split(".")[0].rstrip("_")   # (errno_, struct_: a module named as a macro of C's or a word of C++; json.decoder: of json)
    # (the module made of a library's Enums, Enum_twins: of the parts that the program reaches)
    if stem.startswith("_dyn_enums_") or stem != program and ((ROOT / "stdlib" / (stem + ".py")).exists() or (ROOT / "stdlib" / stem).is_dir()):
        return golden_dir / "stdlib" / program / name
    return golden_dir / name


def one(snakehead: Path, run: tuple[str, list[str], Path, bool], update: bool) -> tuple[int, list[str]]:
    """Generates one program and compares its files with the golden ones, or writes them: how many differ, and how."""
    source, form, golden_dir, effects = run
    failed, said = 0, []
    with tempfile.TemporaryDirectory() as tmp:
        program = Path(source).stem
        # (the ordinary classes held by value: as `build` compiles them)
        values = ["-X", "value-classes"] if program.startswith("value_classes") else []
        cmd = [str(snakehead), "emit", "cpp", str(ROOT / source), "-o", tmp, *form, *values]
        # the files it wrote: a .cppm for each module, the entry point, the source map
        made = subprocess.run(cmd, check=True, capture_output=True, text=True, env={**os.environ, "SNAKEHEAD_CHECK_STATS": "1"})
        written = [Path(ln).name for ln in made.stdout.splitlines()]
        # (a fault that costs types and time, and is seen in nothing else)
        if "inference did not settle" in made.stderr:
            failed += 1
            said.append(f"{source}: inference came to the bound of its runs (Infer.run)")
        if effects:
            # the effects report, without check's closing "FILE: ok"
            r = subprocess.run([str(snakehead), "check", "-X", "no-ast-compare", "--report=effects", str(ROOT / source)],
                               check=True, capture_output=True, text=True)
            report = [ln for ln in r.stdout.splitlines() if not ln.endswith(": ok")]
            Path(tmp, program + ".effects").write_bytes("".join(ln + "\n" for ln in report).encode("utf-8"))
            written.append(program + ".effects")
        for name in written:
            got = Path(tmp, name).read_bytes()
            if name.endswith(CPP_SUFFIXES):
                bad = reserved_identifiers(got.decode("utf-8"))
                if bad:
                    failed += 1
                    said.append(f"{source} {name}: identifiers C++ reserves: {', '.join(sorted(bad)[:20])}")
            golden = golden_path(golden_dir, program, name)
            golden.parent.mkdir(parents=True, exist_ok=True)
            if update:
                golden_dir.mkdir(parents=True, exist_ok=True)
                # keep the checkout's line ends (git's core.autocrlf makes them CRLF on
                # Windows): an unchanged golden then shows no diff
                eol = b"\r\n" if b"\r\n" in (golden.read_bytes() if golden.exists() else b"") else b"\n"
                golden.write_bytes(got.replace(b"\r\n", b"\n").replace(b"\n", eol))
            # A checkout may turn the golden files' LF into CRLF (core.autocrlf), as
            # stubgen --check allows for its stubs.
            elif not golden.exists() or golden.read_bytes().replace(b"\r", b"") != got:
                failed += 1
                old = golden.read_text(encoding="utf-8").splitlines() if golden.exists() else []
                diff = difflib.unified_diff(old, got.decode("utf-8").splitlines(), str(golden), "generated", lineterm="")
                said.append("\n".join(list(diff)[:60]))
    return failed, said


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--update", action="store_true")
    ap.add_argument("--programs", type=Path, metavar="FILE", help="only the programs FILE names by their paths, one a line (tests/affected.py)")
    ap.add_argument("-j", type=int, default=os.cpu_count() or 1, metavar="J", help="programs at once (default: the processors)")
    args = ap.parse_args()
    failed = 0
    runs = [(source, ["--config=build.cxx-modules=true"], GOLDEN, True) for source in PROGRAMS]
    runs += [(source, [], GOLDEN / "headers", False) for source in HEADER_PROGRAMS]
    if args.programs:
        names = set(shard.named(args.programs))
        if unknown := names - {r[0] for r in runs}:
            ap.error(f"--programs: no golden program is {', '.join(sorted(unknown))}")
        runs = [r for r in runs if r[0] in names]
    # (processes: a program's files are read by this test's own Python for about as long as the compiler takes)
    with ProcessPoolExecutor(args.j) as pool:
        for wrong, said in pool.map(one, repeat(args.snakehead), runs, repeat(args.update), chunksize=8):
            failed += wrong
            for text in said:
                print(text)
    if args.update:
        print(f"updated {GOLDEN}")
        return 1 if failed else 0
    print("golden files equal" if not failed else f"{failed} golden file(s) differ (run with --update if intended)")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
