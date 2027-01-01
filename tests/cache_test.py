# SPDX-License-Identifier: MIT
"""The build cache (specification 7.2, 7.6): a copy of tests/cache/farm is built, edited and
built again, and each build must compile exactly the files the edit concerns (`snakehead build
--explain` prints them) and give CPython's output; so is a copy of tests/cache/cycle, whose
modules import each other (an import cycle: one unit for them, PR 4b).

    python tests/cache_test.py [--cc clang|msvc|gcc] [--snakehead PATH] [--keep DIR] [--no-modules]

Each module is two units (COMPILER.md "Build speed", S2): its interface unit (`m.cppm`, the
declarations) and its implementation unit (`m.impl.cpp`, the bodies of its functions and member
functions). An object is keyed by its own C++ and the interface units of the modules it imports
(the implementation unit's by its own interface too), so: an edit of a function's or a method's
body recompiles that module's implementation unit alone; an edit of what a function may raise
recompiles the modules whose C++ changes and what imports a changed interface; an override in an importing module makes the base's method
virtual and so recompiles the base's module and everything depending on it; an edit of what
an importer reads (a signature, a default value, a field, a base class, a dataclass's field)
recompiles the module and everything importing it, while a method's body that adds lines
recompiles the module's interface unit too (the Python lines in its comments), not its
importers; nothing changed
recompiles nothing (and does not even run the front end). A module written without hints is
keyed on the signatures inferred for it, which its callers decide: a call with a new type
recompiles it and its importers (its interface changes), while an edit that infers
the same signature recompiles it alone. The profile is part of every key: a release build
(--release) builds in its own directory beside dev's, so switching profiles compiles nothing
again, and an edit recompiles the same module in each. So are the project's defines=. Other compiler flags (SNAKEHEAD_CLANG_FLAGS,
as another profile or link-time optimisation) rebuild the runtime's objects as well as the
program's. The times are printed for the record.

The compiles run in parallel (`-j`): the first build's --explain lines with `-j 1` and `-j 3`
are the same, in the same order, and a compile that fails prints what a serial build prints (the
first failure in the serial order, alone). Two programs built into one directory, each with a module of the same
name, share the file of that module's BMI: each is built with its own. Two builds at once into one directory (with and
without debug information, which share it) both succeed: the directory's lock runs them one
after the other, so each object is keyed as it was compiled, and a build after them finds its
cache consistent.

The objects of standard modules are kept in the shared cache (the header form): a second
program compiles its own files alone.

The header form is the default, where a module is a header and a
source (`m.hpp` with the declarations, `m.cpp` with the bodies, member functions among them) and
its object is keyed by both and the headers of the modules it includes: the same steps compile
the same modules' sources (`util.cpp` where the module form compiles `util.cppm` or
`util.impl.cpp`).
"""
from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from oracle import require_oracle

ROOT = Path(__file__).resolve().parent.parent
FARM = ROOT / "tests" / "cache" / "farm"

EVERYTHING = {"animals.cppm", "animals.impl.cpp", "chorus.cppm", "chorus.impl.cpp", "util.cppm", "util.impl.cpp",
              "farm.cppm", "farm.impl.cpp", "farm_main.cpp"}
# animals.py and the modules importing it, directly or not (everything but util)
ANIMALS_AND_IMPORTERS = EVERYTHING - {"util.cppm", "util.impl.cpp"}

# (what, edits as (file, old text, new text), the files compiled again with modules, or None not
# to check; the header form compiles m.cpp where these name m.cppm or m.impl.cpp)
STEPS: list[tuple[str, list[tuple[str, str, str]], set[str] | None]] = [
    ("first build", [], EVERYTHING | {"(runtime)"}),
    ("no change", [], set()),
    ("a function's body (util.scale)", [("util.py", "n * 2", "n * 3")], {"util.impl.cpp"}),
    ("a function's body that adds lines (util.scale)",
     [("util.py", "    return n * 3", "    m = n * 3\n    return m")], {"util.impl.cpp"}),
    ("a function's body in the first module (main)", [("farm.py", "scale(21))", "scale(20))")], {"farm.impl.cpp"}),
    # a member function's body is in its module's implementation unit (or source), which no
    # importer reads
    ("a method's body (Animal.speak)", [("animals.py", '" says hello"', '" says hi"')], {"animals.impl.cpp"}),
    ("an override in the first module (Dog.speak makes Animal.speak virtual)",
     [("farm.py", "# (subclasses)",
       'class Dog(Animal):\n    def speak(self) -> str:\n        return self.name + " barks"'),
      ("farm.py", 'xs = [Animal("cow"), Animal("hen")]', 'xs: list[Animal] = [Animal("cow"), Dog("rex")]')],
     {"animals.cppm", "animals.impl.cpp", "chorus.cppm", "chorus.impl.cpp", "farm.cppm", "farm.impl.cpp", "farm_main.cpp"}),
    ("what a function may raise (util.scale raises Negative)",
     [("util.py", "    m = n * 3\n", "    m = n * 3\n    if m < 0:\n        raise Negative()\n")],
     # farm's interface does not name util (its body alone calls scale): only its
     # implementation unit reads util's interface
     {"util.cppm", "util.impl.cpp", "farm.impl.cpp", "farm_main.cpp"}),
    ("no change again", [], set()),
    # a method's body that adds lines moves the Python lines of what follows it in the interface
    # (its comments): the interface unit is compiled again for them, its importers are not
    ("a method's body that adds lines (Animal.legs)",
     [("animals.py", "        return 4", "        n = 4\n        return n")], {"animals.cppm", "animals.impl.cpp"}),
    # what an importer reads of a module changes: the module and everything importing it
    ("a signature (count_legs takes another parameter)",
     [("animals.py", "def count_legs(xs: list[Animal]) -> int:", "def count_legs(xs: list[Animal], extra: int = 0) -> int:"),
      ("animals.py", "    return total", "    return total + extra")], ANIMALS_AND_IMPORTERS),
    ("a default value (count_legs's extra)",
     [("animals.py", "extra: int = 0", "extra: int = 1")], ANIMALS_AND_IMPORTERS),
    ("a field (Animal.age)",
     [("animals.py", "        self.name = name", "        self.name = name\n        self.age = 0")], ANIMALS_AND_IMPORTERS),
    ("a base class (Animal derives from Being)",
     [("animals.py", "class Animal:", "class Being:\n    pass\n\n\nclass Animal(Being):")], ANIMALS_AND_IMPORTERS),
    ("a dataclass the first module uses (animals.Pen)",
     [("animals.py", '"""A base class the other modules use; tests/cache_test.py edits it."""',
       '"""A base class the other modules use; tests/cache_test.py edits it."""\nfrom dataclasses import dataclass\n\n\n'
       '@dataclass\nclass Pen:\n    size: int\n'),
      ("farm.py", "from animals import Animal, count_legs", "from animals import Animal, Pen, count_legs"),
      ("farm.py", "count_legs(xs),", "count_legs(xs), Pen(3).size,")], ANIMALS_AND_IMPORTERS),
    ("a dataclass field (Pen.gate)", [("animals.py", "    size: int\n", "    size: int\n    gate: int = 1\n")], ANIMALS_AND_IMPORTERS),
    ("no change after the interface edits", [], set()),
    # inference (point 6): a module without hints is keyed on the signatures inferred for it
    # (its C++), which its callers decide; the interface unit (or header) is compiled again for
    # its comment (the Python signature), its importers are not
    ("util.scale written without hints (inferred as written: the same signature)",
     [("util.py", "def scale(n: int) -> int:", "def scale(n):")], {"util.cppm", "util.impl.cpp"}),
    ("a call with a float (util.scale inferred anew: its module and its importers)",
     [("farm.py", "scale(20))", "scale(2.5))")],
     # farm's interface does not name util (its body alone calls scale): only its
     # implementation unit reads util's interface
     {"util.cppm", "util.impl.cpp", "farm.impl.cpp", "farm_main.cpp"}),
    ("no change (inferred)", [], set()),
]


RUNTIME = "compile (runtime) "
# --explain's lines on the classes, held by value or objects (Semantic.Value_classes.lines): they say nothing of the cache
VALUE_CLASS = re.compile(r"no ordinary class is held by value: |.+:\d+: .+? is (?:held by value \(\d+ bytes\)$|an object: )")


def cache_lines(stdout: str) -> list[str]:
    """What --explain says of the build: its lines without those on the classes."""
    return [ln for ln in stdout.strip().splitlines() if not VALUE_CLASS.match(ln)]


def build(snakehead: Path, cc: str, src: Path, out: Path, env: dict[str, str], form: list[str]) -> tuple[set[str], bool, str, float]:
    """One `snakehead build --explain`: the program's files compiled, whether it linked, the
    executable, the time. The runtime's units ("compile (runtime) X") are in the set as
    "(runtime)" once if any was compiled."""
    t0 = time.perf_counter()
    r = subprocess.run([str(snakehead), "build", str(src), "--cc", cc, "--build-dir", str(out), "-v", *form],
                       capture_output=True, text=True, env=env)
    elapsed = time.perf_counter() - t0
    if r.returncode != 0:
        raise SystemExit(f"build failed:\n{r.stdout}{r.stderr}")
    lines = r.stdout.strip().splitlines()
    compiled = {ln.split(" ", 1)[1] for ln in lines if ln.startswith("compile ") and not ln.startswith(RUNTIME)}
    if any(ln.startswith(RUNTIME) for ln in lines):
        compiled.add("(runtime)")
    # the object with the source map's number (PROGRAM_map.cpp) goes with any other of the program's
    others = {name for name in compiled if not name.endswith("_map.cpp")}
    if others - {"(runtime)"}:
        compiled = others
    linked = any(ln.startswith("link ") for ln in lines)
    return compiled, linked, lines[-1], elapsed


def explain_lines(snakehead: Path, cc: str, src: Path, out: Path, env: dict[str, str], form: list[str]) -> list[str]:
    """A first build's --explain lines, without the executable's path."""
    shutil.rmtree(out, ignore_errors=True)
    r = subprocess.run([str(snakehead), "build", str(src), "--cc", cc, "--build-dir", str(out), "-v", *form],
                       capture_output=True, text=True, env=env)
    if r.returncode != 0:
        raise SystemExit(f"build failed:\n{r.stdout}{r.stderr}")
    return cache_lines(r.stdout)[:-1]


def run_exe(exe: str) -> str:
    cmd = [os.environ.get("EMSDK_NODE") or "node", exe] if exe.endswith(".js") else [exe]
    return subprocess.run(cmd, capture_output=True, text=True).stdout


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--cc", default="clang")
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--keep", type=Path, help="work in this directory (emptied first) and keep it")
    ap.add_argument("--modules", action="store_true", help="build with C++20 modules (snakehead build --cxx-modules; the header form is the default)")
    ap.add_argument("--no-modules", action="store_true", help="the header form explicitly (the default)")
    args = ap.parse_args()
    require_oracle("tests/cache_test.py")
    form = ["--config=build.cxx-modules=true"] if args.modules else []
    # GCC builds the header form alone (--cc gcc chooses it without --cxx-modules=off)
    headers = not args.modules or args.cc.split("=")[0] == "gcc"

    def named(files: set[str] | None) -> set[str] | None:
        """The files this form compiles: m.cppm and m.impl.cpp, or m.cpp in the header form."""
        if files is None or not headers:
            return files
        return {f[:-len(".impl.cpp")] + ".cpp" if f.endswith(".impl.cpp") else f for f in files if not f.endswith(".cppm")}
    work = args.keep or Path(tempfile.mkdtemp(prefix="snakehead_cache_"))
    if args.keep and work.exists():
        shutil.rmtree(work)
    shutil.copytree(FARM, work / "farm")
    src = work / "farm" / "farm.py"
    out = work / "build"
    # the shared runtime/PCH cache: a directory of this test's own, cold at first, so the first
    # build compiles the runtime and every later build directory reuses it (as a user's does)
    env = {k: v for k, v in os.environ.items() if k not in ("SNAKEHEADPATH",)}
    env["SNAKEHEAD_CACHE_DIR"] = str(work / "cache")
    py_env = {**env, "PYTHONPATH": str(ROOT / "cpython-compat")}
    failed = 0
    rows = ["| step | compiled again | link | time (s) |", "|---|---|---|---|"]

    def step(what: str, expected: set[str] | None, env: dict[str, str], py_env: dict[str, str],
             profile: list[str] | None = None) -> None:
        nonlocal failed
        compiled, linked, exe, elapsed = build(args.snakehead, args.cc, src, out, env, form + (profile or []))
        # -B: no .pyc, which an edit of the same size in the same second would leave stale
        py = subprocess.run([sys.executable, "-B", str(src)], capture_output=True, text=True, env=py_env).stdout
        got = run_exe(exe)
        problems = []
        if expected is not None and compiled != expected:
            problems.append(f"compiled {sorted(compiled)}, expected {sorted(expected)}")
        if expected is not None and linked != bool(expected):
            problems.append("linked" if linked else "not linked")
        if got != py:
            problems.append(f"output {got!r}, CPython {py!r}")
        if problems:
            failed += 1
            print(f"FAIL {what}: " + "; ".join(problems))
        rows.append(f"| {what} | {', '.join(sorted(compiled)) or 'nothing'} | {'yes' if linked else 'no'} | {elapsed:.2f} |")

    for what, edits, expected in STEPS:
        for name, old, new in edits:
            f = work / "farm" / name
            text = f.read_text(encoding="utf-8")
            if old not in text:
                raise SystemExit(f"{what}: {old!r} not in {name}")
            f.write_text(text.replace(old, new, 1), encoding="utf-8")
        step(what, named(expected), env, py_env)
    # the profiles (COMPILER.md, "Build profiles"): release builds in its own directory, so it
    # compiles everything once, and switching back to dev, or to release again, compiles nothing
    everything = named(EVERYTHING)
    step("the release profile (--release: its own directory)", everything | {"(runtime)"}, env, py_env, ["--release"])
    step("no change (release)", set(), env, py_env, ["--release"])
    # (a release build leaves the runtime's debug checks out: with them, the runtime is another one)
    checks = ["--release", "--config=profile.release.debug-checks=true"]
    step("release with --debug-checks: the runtime and the program", everything | {"(runtime)"}, env, py_env, checks)
    step("no change (release, --debug-checks)", set(), env, py_env, checks)
    # (MSVC's runtime as a module is not in the shared cache: Driver.Build.runtime_cache_dir)
    from_cache = {"(runtime)"} if args.cc.split("=")[0] == "msvc" and not headers else set()
    step("release without them: the program again, the runtime from the cache", everything | from_cache, env, py_env, ["--release"])
    step("back to dev (its cache kept)", set(), env, py_env)
    # an edit then concerns each profile's cache on its own
    util = work / "farm" / "util.py"
    util.write_text(util.read_text(encoding="utf-8").replace("m = n * 3", "m = n * 4", 1), encoding="utf-8")
    step("a function's body (util.scale), dev", named({"util.impl.cpp"}), env, py_env)
    step("the same edit, release", named({"util.impl.cpp"}), env, py_env, ["--release"])
    # other compiler flags (SNAKEHEAD_CLANG_FLAGS, as another profile, debug information or link-time
    # optimisation would be) rebuild the runtime's objects too, not only the program's: objects
    # built with other flags are not linked together
    flags_env = {**env, "SNAKEHEAD_CLANG_FLAGS": (env.get("SNAKEHEAD_CLANG_FLAGS", "") + " -DSNAKEHEAD_CACHE_TEST_FLAG").strip()}
    step("other compiler flags (SNAKEHEAD_CLANG_FLAGS): the runtime and the program", everything | {"(runtime)"}, flags_env, py_env)
    step("no change (those flags)", set(), flags_env, py_env)
    step("the flags as before: the program again, the runtime from the cache", everything | from_cache, env, py_env)
    # a module found through SNAKEHEADPATH (PYTHONPATH for CPython): moved out of the program's
    # directory, it is found there, and its new place is in its summary and its C++ (the comment
    # at the top: no importer's object depends on it)
    lib = work / "lib"
    lib.mkdir()
    shutil.move(str(work / "farm" / "util.py"), str(lib / "util.py"))
    sp_env = {**env, "SNAKEHEADPATH": str(lib)}
    step("util.py moved to a SNAKEHEADPATH directory",
         named({"util.cppm", "util.impl.cpp"}), sp_env,
         {**py_env, "PYTHONPATH": os.pathsep.join([str(ROOT / "cpython-compat"), str(lib)])})
    sp_py_env = {**py_env, "PYTHONPATH": os.pathsep.join([str(ROOT / "cpython-compat"), str(lib)])}
    step("no change (SNAKEHEADPATH)", set(), sp_env, sp_py_env)
    py_out = subprocess.run([sys.executable, "-B", str(src)], capture_output=True, text=True, env=sp_py_env).stdout
    # two builds at once into one directory, with and without debug information (which share
    # it): both succeed, and the builds after them find the cache as the last one left it
    procs = [subprocess.Popen([str(args.snakehead), "build", str(src), "--cc", args.cc, "--build-dir", str(out), *form, *extra],
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, env=sp_env)
             for extra in ([], ['--config=profile.dev.debug="none"'])]
    for proc, what in zip(procs, ("with debug information", "without")):
        stdout, stderr = proc.communicate()
        got = run_exe(stdout.strip().splitlines()[-1]) if proc.returncode == 0 else None
        if got != py_out:
            failed += 1
            print(f"FAIL two builds at once, the one {what}: exit status {proc.returncode}, output {got!r}\n{stderr}")
    step("after two builds at once (with and without debug information)", None, sp_env, sp_py_env)
    step("no change after them", set(), sp_env, sp_py_env)
    # the executable's link key (its link options, the objects' keys, the libraries): an
    # executable linked under another key (an older Snakehead's link options, as before the
    # stack reserve) is linked again, compiling nothing, and then left alone. Another
    # Snakehead also misses the build's record of its inputs (<program>.inputs, which names
    # the compiler's digest), so the record goes too and the front end runs.
    compiled, linked, exe, _ = build(args.snakehead, args.cc, src, out, sp_env, form)
    Path(exe + ".key").write_text("an older link key", encoding="utf-8")
    (Path(exe).parent / (Path(exe).stem + ".inputs")).unlink()
    compiled, linked, exe, elapsed = build(args.snakehead, args.cc, src, out, sp_env, form)
    if compiled or not linked:
        failed += 1
        print(f"FAIL another link key: compiled {sorted(compiled)}, linked {linked} (expected nothing, linked)")
    rows.append(f"| another link key (the executable's .key) | {', '.join(sorted(compiled)) or 'nothing'} | {'yes' if linked else 'no'} | {elapsed:.2f} |")
    step("no change after the relink", set(), sp_env, sp_py_env)
    # the link's key names the whole link command, flags included: a changed link flag
    # (SNAKEHEAD_LINK_FLAGS, a flag of the link alone) links again, compiling nothing, a build
    # with it as it was links nothing, and going back links again
    flag = "/NOLOGO" if args.cc.split("=")[0] == "msvc" else "-v"
    link_env = {**sp_env, "SNAKEHEAD_LINK_FLAGS": flag}
    for what, e, relinks in (("a link flag added (SNAKEHEAD_LINK_FLAGS)", link_env, True),
                             ("no change (that link flag)", link_env, False),
                             ("the link flag removed", sp_env, True),
                             ("no change (no link flag)", sp_env, False)):
        compiled, linked, exe, elapsed = build(args.snakehead, args.cc, src, out, e, form)
        if compiled or linked != relinks:
            failed += 1
            print(f"FAIL {what}: compiled {sorted(compiled)}, linked {linked} (expected nothing, linked {relinks})")
        rows.append(f"| {what} | {', '.join(sorted(compiled)) or 'nothing'} | {'yes' if linked else 'no'} | {elapsed:.2f} |")
    # cold builds at once into one shared cache: each build directory is its own, so the
    # builds meet only in the cache, where every runtime object and the precompiled header are
    # published by each of them; all must succeed, give CPython's output, and leave no temporary
    # file behind
    race_cache = work / "race-cache"
    race_env = {**sp_env, "SNAKEHEAD_CACHE_DIR": str(race_cache)}
    procs = [subprocess.Popen([str(args.snakehead), "build", str(src), "--cc", args.cc, "--build-dir", str(work / f"race{i}"), "--explain", *form],
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, env=race_env)
             for i in range(4)]
    race_out = []
    for i, proc in enumerate(procs):
        stdout, stderr = proc.communicate()
        race_out.append(stdout)
        got = run_exe(stdout.strip().splitlines()[-1]) if proc.returncode == 0 else None
        if got != py_out:
            failed += 1
            print(f"FAIL cold build {i} of four at once: exit status {proc.returncode}, output {got!r}\n{stderr}")
    leftovers = sorted(p.name for p in race_cache.rglob("*.tmp"))
    if leftovers:
        failed += 1
        print(f"FAIL cold builds at once left temporary files in the cache: {leftovers}")
    if headers:   # (the module form's objects are of one compile: each makes its own)
        runtime_compiles = [sum(line.startswith(RUNTIME) for line in out.splitlines()) for out in race_out]
        if sum(n > 0 for n in runtime_compiles) != 1:
            failed += 1
            print(f"FAIL cold builds at once: the runtime is compiled by one of them, not {runtime_compiles}")
    rows.append("| four cold builds at once into one cache | " + ("all built" if not failed else "see above") + " | | |")
    # snakehead build --timings: the stages on stderr, and in <program>.timings.json the
    # stages, the jobs and each function's digest (its C++, comment lines dropped); an edit of one
    # method's body changes that function's digest alone
    def timed(edit) -> tuple[dict, str]:
        f = work / "farm" / "animals.py"
        text = f.read_text(encoding="utf-8")
        if not callable(edit) and edit[0] not in text:
            raise SystemExit(f"--timings: {edit[0]!r} not in animals.py")
        f.write_text(edit(text) if callable(edit) else text.replace(*edit, 1), encoding="utf-8")
        r = subprocess.run([str(args.snakehead), "build", str(src), "--cc", args.cc, "--build-dir", str(out), "--timings", *form],
                           capture_output=True, text=True, env=sp_env)
        if r.returncode != 0:
            raise SystemExit(f"build --timings failed:\n{r.stdout}{r.stderr}")
        report = next(out.glob("*-dev/farm.timings.json"))
        return json.loads(report.read_text(encoding="utf-8")), r.stderr

    def digests(t: dict) -> dict[tuple[str, str], str]:
        return {(m, f["name"]): f["digest"] for m, fs in t["functions"].items() for f in fs}
    before, _ = timed(("        n = 4", "        n = 2 + 2"))
    after, stderr = timed(('" says hi"', '" says hey"'))
    def changed(a: dict, b: dict) -> list[tuple[str, str]]:
        # the functions whose digest changed, and the ones only one side has (gone, renamed or new)
        return sorted(k for k in a.keys() | b.keys() if a.get(k) != b.get(k))
    old, new = digests(before), digests(after)
    stages = [s["stage"] for s in after["stages"]]
    jobs = [j["job"] for j in after["jobs"]]
    problems = []
    if changed(old, new) != [("animals", "snk::animals::Animal::speak")]:
        problems.append(f"the functions whose digest changed: {changed(old, new)}")
    if not {"parse", "check", "lower", "emit", "program", "compile", "link", "other"} <= set(stages):
        problems.append(f"stages {stages}")
    if abs(sum(s["seconds"] for s in after["stages"]) - after["total"]) > 1e-5:
        problems.append(f"the stages add up to {sum(s['seconds'] for s in after['stages'])}, the total is {after['total']}")
    want = {"form": "headers" if headers else "modules", "profile": "dev"}
    if after.get("version") != 1 or any(after.get("context", {}).get(k) != v for k, v in want.items()):
        problems.append(f"version {after.get('version')}, context {after.get('context')}")
    unit = "animals.cpp" if headers else "animals.impl.cpp"
    if not any(unit in j for j in jobs):
        problems.append(f"jobs {jobs}")
    if "timings (seconds):" not in stderr:
        problems.append("no table on stderr")
    rows.append(f"| --timings: a method's body (Animal.speak) | {'its digest alone changed' if not problems else 'WRONG'} | | |")
    if problems:
        failed += 1
        print("FAIL --timings: " + "; ".join(problems))
    # a line moved above every function of animals.py: no function's digest changes. The code
    # carries Python lines (every function's fn_ for the traceback, C1 part 4) and each
    # test's line, but the digests print those as 0; the comment lines (file.py:N) move and are
    # dropped (COMPILER.md "Timings", B6)
    moved, _ = timed(lambda text: "\n" + text)
    moved_changed = changed(new, digests(moved))
    rows.append(f"| --timings: a line moved above animals.py's functions | "
                f"{'no digest changed' if not moved_changed else 'WRONG'} | | |")
    if moved_changed:
        failed += 1
        print("FAIL --timings, a moved line changed: " + "; ".join(f"{m}: {n}" for m, n in moved_changed))
    # the code lowering names from a place: a closure struct, a comprehension temporary and a
    # for/else flag; a line moved above them changes no digest either (B6)
    digests_src = work / "digests"
    shutil.copytree(ROOT / "tests" / "cache" / "digests", digests_src)
    digests_file = digests_src / "digests.py"
    digests_out = work / "digests_build"

    def digests_of() -> dict[tuple[str, str], str] | None:
        r = subprocess.run([str(args.snakehead), "build", str(digests_file), "--cc", args.cc,
                            "--build-dir", str(digests_out), "--timings", *form], capture_output=True, text=True, env=env)
        if r.returncode != 0:
            print("FAIL --timings, digests program: build failed:\n" + r.stderr)
            return None
        report = next(digests_out.glob("*-dev/*.timings.json"))
        return digests(json.loads(report.read_text(encoding="utf-8")))

    before_d = digests_of()
    digests_file.write_text("\n" + digests_file.read_text(encoding="utf-8"), encoding="utf-8")
    after_d = digests_of()
    if before_d is None or after_d is None:
        failed += 1
    else:
        named_changed = changed(before_d, after_d)
        rows.append(f"| --timings: a line moved above closures and comprehensions | "
                    f"{'no digest changed' if not named_changed else 'WRONG'} | | |")
        if named_changed:
            failed += 1
            print("FAIL --timings, a moved line changed closures/comprehensions: "
                  + "; ".join(f"{m}: {n}" for m, n in named_changed))
    # snakehead build --timings: the whole-program facts each function's, method's or class's
    # lowering read (B6, Semantic.Facts). A lower+emit cache's key is the module's own
    # digest and this record, so: a line moved above a module's functions changes no record (an
    # owner is a name, not a position, and a fact is a value, not a line), and an edit that
    # changes a fact (what a callee may raise) changes the record of that callee's lowering and
    # of every function whose lowering read it, while an unrelated method's record stays.
    facts_src = work / "facts"
    shutil.copytree(ROOT / "tests" / "cache" / "farm", facts_src)
    facts_file = facts_src / "farm.py"

    def facts_of(out: Path) -> dict[tuple[str, str], str] | None:
        shutil.rmtree(out, ignore_errors=True)
        r = subprocess.run([str(args.snakehead), "build", str(facts_file), "--cc", args.cc,
                            "--build-dir", str(out), "--timings", *form], capture_output=True, text=True, env=env)
        if r.returncode != 0:
            print("FAIL --timings, facts: build failed:\n" + r.stderr)
            return None
        report = next(out.glob("*-dev/farm.timings.json"))
        t = json.loads(report.read_text(encoding="utf-8"))
        return {(m, f["owner"]): f["digest"] for m, fs in t["facts"].items() for f in fs}

    facts_before = facts_of(work / "facts_b1")
    (facts_src / "animals.py").write_text("\n" + (facts_src / "animals.py").read_text(encoding="utf-8"), encoding="utf-8")
    facts_moved = facts_of(work / "facts_b2")
    def edit_facts(name: str, old: str, new: str) -> None:
        f = facts_src / name
        text = f.read_text(encoding="utf-8")
        if old not in text:
            raise SystemExit(f"--timings, facts: {old!r} not in {name}")
        f.write_text(text.replace(old, new, 1), encoding="utf-8")
    edit_facts("util.py", "    return n * 2",
               "    n = n * 2\n    if n < 0:\n        raise Negative()\n    return n")
    facts_raised = facts_of(work / "facts_b3")
    if facts_before is None or facts_moved is None or facts_raised is None:
        failed += 1
    else:
        moved_changed = changed(facts_before, facts_moved)
        raised_changed = changed(facts_before, facts_raised)
        rows.append(f"| --timings: facts read, a line moved above animals.py | "
                    f"{'no record changed' if not moved_changed else 'WRONG'} | | |")
        if not facts_before:
            failed += 1
            print("FAIL --timings, facts: no record was written")
        if moved_changed:
            failed += 1
            print("FAIL --timings, facts, a moved line changed: "
                  + "; ".join(f"{m}: {o}" for m, o in moved_changed))
        # the callee's and its caller's records (farm.main calls util.scale); not the method's
        # of an unrelated module (animals.Animal.speak)
        want_changed = {("util", "f:util:scale"), ("farm", "f:farm:main")}
        if not want_changed <= set(raised_changed):
            failed += 1
            print(f"FAIL --timings, facts, a callee now raises: changed {raised_changed}, expected {want_changed} among them")
        unrelated = [k for k in raised_changed if k[0] == "animals" and k[1].endswith("Animal.speak")]
        if unrelated:
            failed += 1
            print(f"FAIL --timings, facts, an unrelated method's record changed: {unrelated}")
        rows.append("| --timings: facts read, a callee now raises | "
                    + ("its and its caller's record changed, not an unrelated method's" if not unrelated else "WRONG")
                    + " | | |")
    # ... and what the shadow stack asks of a callee: whether a collection may run in it (steps), whether
    # it allocates, whether it is small enough to be marked for inlining
    text = (facts_src / "util.py").read_text(encoding="utf-8")
    for what, body in (("a collection may run in a callee", "    return len([n] * n)"),
                       ("a callee may make a big int", "    n = n * n\n    n = n * n\n    return n"),
                       ("a callee is no longer small", "    n = max(n, 1)\n" * 14 + "    return n")):
        (facts_src / "util.py").write_text(text[:text.index("def scale")] + "def scale(n: int) -> int:\n    return n\n", encoding="utf-8")
        plain = facts_of(work / "facts_b4")
        (facts_src / "util.py").write_text(text[:text.index("def scale")] + "def scale(n: int) -> int:\n" + body + "\n", encoding="utf-8")
        other = facts_of(work / "facts_b4")
        got = set(changed(plain, other)) if plain is not None and other is not None else set()
        # (its size is a fact of its own lowering alone: the inlining is the C++ compiler's; that it
        # allocates, of its callers': its own C++ follows its body, whose digest changed)
        want = {("util", "f:util:scale") if "small" in what else ("farm", "f:farm:main")}
        want |= {("util", "f:util:scale")} if "collection" in what else set()
        rows.append(f"| --timings: facts read, {what} | {'the records of those that read it changed' if want <= got else 'WRONG'} | | |")
        if not want <= got:
            failed += 1
            print(f"FAIL --timings, facts, {what}: changed {sorted(got)}, expected {sorted(want)} among them")
    # a line more in a module with a function so small that its body may stand in the header, with its Python lines: a dev build
    # (the header form) has it in the source alone, and compiles no other module again
    (work / "lines").mkdir()
    small = work / "lines" / "small.py"
    small.write_text("def one(n: int) -> int:\n    return len([n]) + n\n", encoding="utf-8")
    (work / "lines" / "program.py").write_text("import small\n\nprint(small.one(1))\n", encoding="utf-8")
    for what, above, expected in (("first", "", {"program.cpp", "small.cpp"}), ("a line more above it", "# a line\n", {"small.cpp"})):
        small.write_text(above + small.read_text(encoding="utf-8"), encoding="utf-8")
        r = subprocess.run([str(args.snakehead), "build", "--explain", "--runtime", str(ROOT / "runtime"), "--build-dir", str(work / "lines" / "build"),
                            str(work / "lines" / "program.py")], capture_output=True, text=True, env=env)
        got = {line.split()[1] for line in r.stdout.splitlines() if line.startswith("compile ")} & {"program.cpp", "small.cpp"}
        rows.append(f"| a small function of another module, dev: {what} | {', '.join(sorted(got)) if got == expected else 'WRONG'} | | |")
        if r.returncode != 0 or got != expected:
            failed += 1
            print(f"FAIL a small function of another module, {what}: {r.stderr[-500:]} compiled {sorted(got)}, expected {sorted(expected)}")
    # an import cycle (PR 4b): its modules share one unit (right.cycle_.cppm, after right,
    # the cycle's first module in the program's order), each keeps its implementation unit and a
    # forwarding module (or its source and a forwarding header). A body in one module of the
    # cycle recompiles its implementation unit alone; what the unit declares recompiles the unit,
    # every module of the cycle and every importer; breaking the cycle leaves no stale unit.
    shutil.copytree(ROOT / "tests" / "cache" / "cycle", work / "cycle")
    ring = work / "cycle" / "ring.py"
    members = {"right.cppm", "right.impl.cpp", "left.cppm", "left.impl.cpp"}
    importers = {"ring.cppm", "ring.impl.cpp", "ring_main.cpp"}
    cycle_steps: list[tuple[str, list[tuple[str, str, str]], set[str]]] = [
        ("an import cycle: the first build", [], {"right.cycle_.cppm"} | members | importers),
        ("an import cycle: no change", [], set()),
        ("a body in one module of the cycle (left.greet)", [("left.py", '"hello, "', '"hi, "')], {"left.impl.cpp"}),
        ("a signature in one module of the cycle (right.decorate)",
         [("right.py", "def decorate(s: str) -> str:", 'def decorate(s: str, mark: str = "!") -> str:'),
          ("right.py", '+ ">"', '+ ">" + mark')],
         # ring's interface does not name right's declarations (its body alone calls decorate)
         {"right.cycle_.cppm"} | members | {"ring.impl.cpp", "ring_main.cpp"}),
        ("the cycle broken (right no longer imports left)",
         [("right.py", "import left\n", ""), ("right.py", "left.shout(s)", "s.upper()")], members | importers),
    ]
    for what, edits, expected in cycle_steps:
        for name, old, new in edits:
            f = work / "cycle" / name
            text = f.read_text(encoding="utf-8")
            if old not in text:
                raise SystemExit(f"{what}: {old!r} not in {name}")
            f.write_text(text.replace(old, new, 1), encoding="utf-8")
        compiled, linked, exe, elapsed = build(args.snakehead, args.cc, ring, out, env, form)
        py = subprocess.run([sys.executable, "-B", str(ring)], capture_output=True, text=True, env=py_env).stdout
        got = run_exe(exe)
        problems = []
        if compiled != named(expected):
            problems.append(f"compiled {sorted(compiled)}, expected {sorted(named(expected) or set())}")
        if got != py:
            problems.append(f"output {got!r}, CPython {py!r}")
        if problems:
            failed += 1
            print(f"FAIL {what}: " + "; ".join(problems))
        rows.append(f"| {what} | {', '.join(sorted(compiled)) or 'nothing'} | {'yes' if linked else 'no'} | {elapsed:.2f} |")
    stale = [f for f in ("right.cycle_.cppm", "right.cycle_.hpp") if (Path(exe).parent / f).exists()]
    if stale:
        failed += 1
        print(f"FAIL the cycle broken: {', '.join(stale)} left in the build directory")
    # two programs built into one directory, each with a module of the same name (a host's
    # tasks.cppm, a program tasks.py): one BMI file for the two, which must be the one of the
    # program being built, also where only its importers are compiled again
    if not headers:
        shutil.copytree(ROOT / "tests" / "hosts", work / "hosts", ignore=shutil.ignore_patterns("build", "__pycache__"))
        shared = work / "shared_build"
        entries, tasks = work / "hosts" / "entries" / "entries.py", work / "hosts" / "tasks" / "tasks.py"
        before = run_exe(build(args.snakehead, args.cc, entries, shared, env, form)[2])
        other = run_exe(build(args.snakehead, args.cc, tasks, shared, env, form)[2])
        text = entries.read_text(encoding="utf-8")
        entries.write_text(text.replace("a stale Boom was caught", "an old Boom was caught") + "\n\nclass Later(Boom):\n    pass\n", encoding="utf-8")
        for what, src, expected in [("the first, edited", entries, before), ("the second, unchanged", tasks, other),
                                    ("the first, unchanged", entries, before)]:
            what = f"two programs with a module of one name: {what}"
            compiled, linked, exe, elapsed = build(args.snakehead, args.cc, src, shared, env, form)
            if not expected or run_exe(exe) != expected:
                failed += 1
                print(f"FAIL {what}: output {run_exe(exe)!r}, expected {expected!r}")
            rows.append(f"| {what} | {', '.join(sorted(compiled)) or 'nothing'} | {'yes' if linked else 'no'} | {elapsed:.2f} |")
    # the objects of standard modules in the shared cache (the header form): a second program in a
    # directory of its own takes them; also two cold builds at once, a cache cleared, one that
    # cannot be written, and what no build has used for long
    if headers:
        std_cache = work / "std_cache"
        std_env = {**env, "SNAKEHEAD_CACHE_DIR": str(std_cache)}
        std = work / "std"
        std.mkdir()
        programs = []
        for k in range(4):
            f = std / f"uses_{k}.py"
            f.write_text(f"import bisect\nimport textwrap\n\nprint(textwrap.indent('a', ' ' * {k}), bisect.bisect_left([1, 2, 3], {k}))\n", encoding="utf-8")
            programs.append((f, subprocess.run([sys.executable, "-B", str(f)], capture_output=True, text=True, env=py_env).stdout))

        def std_build(k: int, out_dir: str, env2: dict[str, str]) -> tuple[set[str], str]:
            f, py = programs[k]
            compiled, _, exe, _ = build(args.snakehead, args.cc, f, work / out_dir, env2, form)
            got = run_exe(exe)
            return {c for c in compiled if c != "(runtime)"}, "" if got == py else f"output {got!r}, CPython {py!r}"

        def std_step(what: str, compiled: set[str], wrong: str, expected: set[str]) -> int:
            problem = wrong or ("" if compiled == expected else f"compiled {sorted(compiled)}, expected {sorted(expected)}")
            if problem:
                print(f"FAIL {what}: {problem}")
            rows.append(f"| {what} | {', '.join(sorted(compiled)) or 'nothing'} | | |")
            return 1 if problem else 0

        def own(k: int) -> set[str]:
            return {f"uses_{k}.cpp", f"uses_{k}_main.cpp"}

        modules_of_std = {"bisect.cpp", "textwrap.cpp"}
        with ThreadPoolExecutor(2) as pool:
            both = list(pool.map(lambda k: std_build(k, f"std_{k}", std_env), [0, 1]))
        for k in (0, 1):
            compiled, wrong = both[k]
            failed += std_step(f"standard modules, two cold builds at once: program {k}", compiled - modules_of_std, wrong, own(k))
        failed += std_step("standard modules: another program, in a new directory", *std_build(2, "std_2", std_env), own(2))
        # one entry not used for 20 days goes when an object is put in, the others stay
        # (of the two builds at once each made the runtime, so each may have entries: the one used last)
        old = max((std_cache / "std").glob("bisect-*"), key=lambda d: max(f.stat().st_mtime for f in d.iterdir()))
        for f in [*old.iterdir(), std_cache / "std" / "pruned"]:
            os.utime(f, (time.time() - 20 * 86400,) * 2)
        for d in (std_cache / "std").glob("textwrap-*"):
            shutil.rmtree(d)
        failed += std_step("standard modules: an entry gone, another too old", *std_build(3, "std_3", std_env), own(3) | {"textwrap.cpp"})
        left = sorted({d.name.split("-")[0] for d in (std_cache / "std").iterdir() if d.is_dir()})
        if not old.exists():   # (used just now, so it is not too old any more)
            failed += 1
            print(f"FAIL standard modules: a used entry was pruned: {left}")
        for f in [*old.iterdir(), std_cache / "std" / "pruned"]:
            os.utime(f, (time.time() - 20 * 86400,) * 2)
        for d in (std_cache / "std").glob("textwrap-*"):
            shutil.rmtree(d)
        f = std / "uses_4.py"
        f.write_text("import textwrap\n\nprint(textwrap.dedent(' a'))\n", encoding="utf-8")
        programs.append((f, "a\n"))
        failed += std_step("standard modules: a program that does not use the old entry", *std_build(4, "std_4", std_env), own(4) | {"textwrap.cpp"})
        if old.exists():
            failed += 1
            print("FAIL standard modules: the entry of 20 days ago is still there")
        # the runtime's objects and its precompiled header too: entries of 20 days ago go when another
        # is put in (other compiler flags make one), and a program built with them is built again,
        # though the header its own copy of the precompiled one was made from is gone
        entries_before = {k: {d for d in (std_cache / k).glob("*") if d.is_dir()} for k in ("runtime", "pch")}
        for f in std_cache.rglob("*"):
            if f.is_file():
                os.utime(f, (time.time() - 20 * 86400,) * 2)
        other_env = {**std_env, "SNAKEHEAD_CLANG_FLAGS": (std_env.get("SNAKEHEAD_CLANG_FLAGS", "") + " -DSNAKEHEAD_CACHE_TEST_LIMIT").strip()}
        failed += std_step("the runtime's cache: other flags", *std_build(0, "std_6", other_env), own(0) | modules_of_std)
        kept = [str(d) for ds in entries_before.values() for d in ds if d.exists()]
        if kept or not entries_before["runtime"]:
            failed += 1
            print(f"FAIL the runtime's cache: entries of 20 days ago are still there: {kept}")
        text = programs[2][0].read_text(encoding="utf-8")
        programs[2][0].write_text(text.replace("'a'", "'b'"), encoding="utf-8")
        programs[2] = (programs[2][0], programs[2][1].replace("a", "b"))
        failed += std_step("the runtime's cache: an edit of a program whose entries are gone", *std_build(2, "std_2", std_env), {"uses_2.cpp"})
        failed += std_step("the runtime's cache: a new program after that", *std_build(1, "std_7", std_env), own(1) | modules_of_std)
        shutil.rmtree(std_cache)
        failed += std_step("standard modules: no change after the cache was cleared", *std_build(2, "std_2", std_env), set())
        shutil.rmtree(std_cache, ignore_errors=True)
        std_cache.write_text("not a directory", encoding="utf-8")
        failed += std_step("standard modules: a cache that cannot be written", *std_build(3, "std_5", std_env), own(3) | modules_of_std)
    # the shared cache deleted: a program built before is built again after an edit, though the
    # header its copy of the precompiled one was made from is another file now
    cleared, one = work / "cleared_cache", work / "one.py"
    cleared_env = {**env, "SNAKEHEAD_CACHE_DIR": str(cleared)}
    one.write_text("print('a')\n", encoding="utf-8")
    build(args.snakehead, args.cc, one, work / "one_build", cleared_env, form)
    shutil.rmtree(cleared, ignore_errors=True)
    for what, text, expected in [("no change", "a", set()), ("an edit", "b", {"one.cpp"} if headers else {"one.cppm", "one.impl.cpp"})]:
        what = f"the shared cache deleted: {what}"
        one.write_text(f"print('{text}')\n", encoding="utf-8")
        compiled, linked, exe, elapsed = build(args.snakehead, args.cc, one, work / "one_build", cleared_env, form)
        got = run_exe(exe)
        if compiled - {"(runtime)"} != expected or got != text + "\n":
            failed += 1
            print(f"FAIL {what}: compiled {sorted(compiled)}, output {got!r}")
        rows.append(f"| {what} | {', '.join(sorted(compiled)) or 'nothing'} | {'yes' if linked else 'no'} | {elapsed:.2f} |")
    # a header of the system's written again, as a system update does: the precompiled header that read it is
    # made again, in a build directory that had one and from the shared cache for a new one
    if headers and sys.platform == "linux" and args.cc.split("=")[0] == "clang":
        found = [f for f in (Path("/usr/include/bits/types.h"), *Path("/usr/include").glob("*/bits/types.h")) if f.is_file()]
        header = work / "system_headers" / "bits" / "types.h"
        header.parent.mkdir(parents=True)
        header.write_bytes(found[0].read_bytes())
        flags = (env.get("SNAKEHEAD_CLANG_FLAGS", "") + f" -isystem{work / 'system_headers'}").strip()
        updated_env = {**env, "SNAKEHEAD_CACHE_DIR": str(work / "updated_cache"), "SNAKEHEAD_CLANG_FLAGS": flags}
        for what, where, text, update, again in [
                ("a first build", "updated", "a", False, True), ("no update", "updated", "b", False, False),
                ("a system update", "updated", "c", True, True), ("a new directory after it", "updated_2", "d", False, False)]:
            if update:
                header.write_bytes(header.read_bytes() + b"/* updated */\n")
            one.write_text(f"print('{text}')\n", encoding="utf-8")
            r = subprocess.run([str(args.snakehead), "run", "--native", str(one), "--cc", args.cc, "--build-dir", str(work / where), "-v", *form],
                               capture_output=True, text=True, env=updated_env)
            made = "snakehead-pch.hpp" in r.stdout
            if r.returncode != 0 or r.stdout.splitlines()[-1:] != [text] or made != again:
                failed += 1
                print(f"FAIL system headers: {what}: exit status {r.returncode}, precompiled header made: {made}\n{r.stdout[-300:]}{r.stderr[-600:]}")
            rows.append(f"| system headers: {what} | {'the precompiled header' if made else ''} | | |")
    # one build directory used with two runtimes (two checkouts): the second's is compiled, though the
    # first's objects are newer than any of its files (they would go into the shared cache as its own)
    second = work / "second_runtime"
    shutil.copytree(ROOT / "runtime", second, ignore=shutil.ignore_patterns("__pycache__"))
    changed = second / "src" / "text.cpp"
    kept, text = changed.stat(), changed.read_text(encoding="utf-8")
    changed.write_text(text.replace('"True"', '"TRUE"'), encoding="utf-8")
    os.utime(changed, ns=(kept.st_atime_ns, kept.st_mtime_ns))
    one.write_text("print(str(True))\n", encoding="utf-8")
    for what, runtime, expected in [("a build directory's first runtime", ROOT / "runtime", "True\n"), ("another runtime there", second, "TRUE\n")]:
        compiled, linked, exe, elapsed = build(args.snakehead, args.cc, one, work / "two_runtimes", env, [*form, "-X", f"runtime={str(runtime)}"])
        got = run_exe(exe)
        if got != expected:
            failed += 1
            print(f"FAIL {what}: output {got!r}, expected {expected!r}")
        rows.append(f"| {what} | {', '.join(sorted(compiled)) or 'nothing'} | {'yes' if linked else 'no'} | {elapsed:.2f} |")
    # the runtime's files written again as they were, and another compiler that gives the same commands: the runtime and the standard
    # modules are taken from the cache. A change of a file, whatever its time says, makes them again, and so for the program
    if headers:
        one.write_text("import textwrap\n\nprint(textwrap.dedent(' a'), str(True))\n", encoding="utf-8")
        other = work / "other" / args.snakehead.name
        other.parent.mkdir()
        other.write_bytes(args.snakehead.read_bytes() + b"\0")
        other.chmod(0o755)
        again_env = {**env, "SNAKEHEAD_STDLIB": str(ROOT / "stdlib")}
        runtime_text, runtime_time = changed.read_text(encoding="utf-8"), changed.stat()
        again_steps: list[tuple[str, Path, str, str | None, bool]] = [
            ("a first build", args.snakehead, runtime_text, None, True), ("its files written again", args.snakehead, runtime_text, None, False),
            ("another compiler", other, runtime_text, None, False),
            ("a file changed, its time kept", args.snakehead, runtime_text.replace('"TRUE"', '"YES"'), "keep", True),
            ("the change taken back", args.snakehead, runtime_text, None, False)]
        for i, (what, compiler, text, time_, makes) in enumerate(again_steps):
            if i > 0:
                changed.write_text(text, encoding="utf-8")
            if time_ == "keep":
                os.utime(changed, ns=(runtime_time.st_atime_ns, runtime_time.st_mtime_ns))
            compiled, linked, exe, elapsed = build(compiler, args.cc, one, work / f"again_{i}", {**again_env, "SNAKEHEAD_CACHE_DIR": str(work / "again_cache")},
                                                   [*form, "--runtime", str(second)])
            got, wanted = run_exe(exe), "a YES\n" if "YES" in text else "a TRUE\n"
            made = "(runtime)" in compiled, "textwrap.cpp" in compiled
            if got != wanted or made != (makes, makes):
                failed += 1
                print(f"FAIL the runtime's contents: {what}: output {got!r}, expected {wanted!r}; the runtime compiled, textwrap compiled: {made}, expected {makes}")
            rows.append(f"| the runtime's contents: {what} | {', '.join(sorted(compiled)) or 'nothing'} | {'yes' if linked else 'no'} | {elapsed:.2f} |")
    # nothing changed: the front end does not run (--timings says so); it does where the build had a
    # warning to show, which is shown again, and where a warning is now an error
    quiet, warns = work / "quiet.py", work / "warns.py"
    quiet.write_text("print(1)\n", encoding="utf-8")
    warns.write_text("x: float = 3\nprint(x)\n", encoding="utf-8")
    for what, prog, extra, status, expected in [
            ("a first build", quiet, [], 0, "timings (seconds):"),
            ("the same again", quiet, [], 0, "timings (seconds), nothing changed:"),
            ("ranges checked", quiet, ["-X", "assert-ranges"], 0, "timings (seconds):"),
            ("a build with a warning", warns, [], 0, "warning: differs from CPython"),
            ("the same again, with a warning", warns, [], 0, "warning: differs from CPython"),
            ("the warning off", warns, ['--config=lints.cpython-diff="off"'], 0, "timings (seconds):"),
            ("the warning off, again", warns, ['--config=lints.cpython-diff="off"'], 0, "timings (seconds), nothing changed:"),
            ("the warning an error", warns, ['--config=lints.cpython-diff="error"'], 1, "error: differs from CPython")]:
        r = subprocess.run([str(args.snakehead), "build", str(prog), "--cc", args.cc, "--build-dir", str(work / "no_change"), "--timings", *form, *extra],
                           capture_output=True, text=True, env=env)
        if r.returncode != status or expected not in r.stderr:
            failed += 1
            print(f"FAIL {what}: exit status {r.returncode}, no {expected!r} in {r.stderr!r}")
    # a deep import chain: mod_i imports mod_{i-1}, and the program imports the last (B6:
    # a unit's whole import closure and each interface digest are computed once per build, the
    # plan's O(N^2) part). Every object is keyed by its whole closure, not only its direct
    # import: a body edit in the middle recompiles that module's implementation unit alone, and
    # a signature change there recompiles it and every module downstream of it, which read its
    # interface through the closure.
    nchain = 8
    k = nchain // 2
    chain_dir = work / "chain"
    chain_dir.mkdir()
    (chain_dir / "mod_0.py").write_text("def step_0(x: int) -> int:\n    return x + 0\n", encoding="utf-8")
    for i in range(1, nchain):
        (chain_dir / f"mod_{i}.py").write_text(
            f"from mod_{i-1} import step_{i-1}\n\n\ndef step_{i}(x: int) -> int:\n    return step_{i-1}(x) + {i}\n",
            encoding="utf-8")
    chain_app = chain_dir / "app.py"
    chain_app.write_text(f"from mod_{nchain - 1} import step_{nchain - 1}\n\n\nprint(step_{nchain - 1}(0))\n",
                         encoding="utf-8")
    chain_out = work / "chain_build"
    def module_files(first: int) -> set[str]:
        return {f"mod_{i}{suffix}" for i in range(first, nchain) for suffix in (".cppm", ".impl.cpp")}
    chain_all = module_files(0) | {"app.cppm", "app.impl.cpp", "app_main.cpp"}
    # the changed interface, and the implementation units downstream of it, whose keys hold
    # it through their closure; an importer's interface names only what it declares
    chain_downstream = {f"mod_{k}.cppm"} | {f"mod_{i}.impl.cpp" for i in range(k, nchain)} | {"app.impl.cpp", "app_main.cpp"}
    chain_steps: list[tuple[str, list[tuple[str, str, str]], set[str]]] = [
        (f"a chain of {nchain} modules: the first build (the runtime from the cache)", [], chain_all | from_cache),
        ("the chain: no change", [], set()),
        (f"a body in the middle of the chain (mod_{k}.step_{k})",
         [(f"mod_{k}.py", f"+ {k}\n", f"+ {k + 1}\n")], {f"mod_{k}.impl.cpp"}),
        (f"a signature in the middle of the chain (mod_{k}.step_{k})",
         [(f"mod_{k}.py", f"def step_{k}(x: int) -> int:", f"def step_{k}(x: int, y: int = 0) -> int:"),
          (f"mod_{k}.py", f"+ {k + 1}\n", f"+ {k + 1} + y\n")], chain_downstream),
    ]
    for what, edits, expected in chain_steps:
        for name, old, new in edits:
            f = chain_dir / name
            text = f.read_text(encoding="utf-8")
            if old not in text:
                raise SystemExit(f"{what}: {old!r} not in {name}")
            f.write_text(text.replace(old, new, 1), encoding="utf-8")
        compiled, linked, exe, elapsed = build(args.snakehead, args.cc, chain_app, chain_out, env, form)
        py = subprocess.run([sys.executable, "-B", str(chain_app)], capture_output=True, text=True, env=py_env).stdout
        got = run_exe(exe)
        problems = []
        if compiled != named(expected):
            problems.append(f"compiled {sorted(compiled)}, expected {sorted(named(expected) or set())}")
        if got != py:
            problems.append(f"output {got!r}, CPython {py!r}")
        if problems:
            failed += 1
            print(f"FAIL {what}: " + "; ".join(problems))
        rows.append(f"| {what} | {', '.join(sorted(compiled)) or 'nothing'} | {'yes' if linked else 'no'} | {elapsed:.2f} |")
    # the parallel build (-j) prints as the serial one does
    serial = explain_lines(args.snakehead, args.cc, src, work / "build-j1", sp_env, form + ["-j", "1"])
    parallel = explain_lines(args.snakehead, args.cc, src, work / "build-j3", sp_env, form + ["-j", "3"])
    rows.append(f"| a first build with -j 1 and with -j 3 | {'the same --explain lines' if serial == parallel else 'DIFFERENT'} | | |")
    if serial != parallel:
        failed += 1
        print(f"FAIL -j 3 printed {parallel}, -j 1 {serial}")
    # the project's defines= are part of every key: another list compiles the program's files again
    project = work / "defines.toml"
    with_project = [*form, "--manifest-path", str(project)]
    for what, defines, again in (("a build with defines=", '"CACHE_TEST=1"', True), ("the same defines=", '"CACHE_TEST=1"', False),
                                 ("another define", '"CACHE_TEST=2"', True), ("no define", "", True)):
        project.write_text(f"[host]\ndefines = [{defines}]\n", encoding="utf-8")
        compiled, linked, exe, elapsed = build(args.snakehead, args.cc, chain_app, work / "build-defines", env, with_project)
        rows.append(f"| {what} | {', '.join(sorted(compiled)) or 'nothing'} | {'yes' if linked else 'no'} | {elapsed:.2f} |")
        # the runtime aside: the header form precompiles its headers once per list of defines
        expected = named(chain_all) if again else set()
        if compiled - {"(runtime)"} != expected:
            failed += 1
            print(f"FAIL {what}: compiled {sorted(compiled)}, expected {sorted(expected or set())}")
    # --cpu native: the keys hold the processor it stands for, not the word, so that a cache or a build directory
    # that comes to another machine gives nothing of the first. A second processor is faked: a compiler that answers
    # -### with $SNAKEHEAD_FAKE_CPU and otherwise is clang
    if args.cc.split("=")[0] == "clang" and sys.platform != "win32":
        real = args.cc.split("=", 1)[1] if "=" in args.cc else shutil.which("clang++")
        asked = work / "asked"
        fake = work / "fake-clang" / "clang++"
        fake.parent.mkdir()
        fake.write_text("#!/bin/sh\n"
                        'for a in "$@"; do\n'
                        '  [ "$a" = "-###" ] && { echo asked >> "$SNAKEHEAD_FAKE_ASKED"; '
                        'echo " \\"clang\\" \\"-cc1\\" \\"-target-cpu\\" \\"$SNAKEHEAD_FAKE_CPU\\"" >&2; exit 0; }\n'
                        "done\n"
                        f'exec "{real}" "$@"\n', encoding="utf-8")
        fake.chmod(0o755)
        native = [*form, "--release", '--config=profile.release.cpu="native"']
        for what, extra, cpu, again, times in (
                ("--cpu native: a first build", native, "first", True, 1),
                ("the same processor", native, "first", False, 1),
                ("another processor", native, "second", True, 1),
                ("a release build without --cpu", [*form, "--release"], "second", True, 0)):
            asked.write_text("", encoding="utf-8")
            fake_env = {**env, "SNAKEHEAD_FAKE_CPU": cpu, "SNAKEHEAD_FAKE_ASKED": str(asked)}
            compiled, linked, exe, elapsed = build(args.snakehead, f"clang={fake}", chain_app, work / "build-cpu", fake_env, extra)
            rows.append(f"| {what} | {', '.join(sorted(compiled)) or 'nothing'} | {'yes' if linked else 'no'} | {elapsed:.2f} |")
            expected = named(chain_all) if again else set()
            count = len(asked.read_text(encoding="utf-8").splitlines())
            if compiled - {"(runtime)"} != expected or linked != again or count != times or (what == "another processor" and "(runtime)" not in compiled):
                failed += 1
                print(f"FAIL {what}: compiled {sorted(compiled)}, expected {sorted(expected or set())}; linked {linked}; "
                      f"the compiler asked {count} times, expected {times}")
    # a compile that fails: every unit fails (a header clang does not find), and the build prints
    # the first failure of the serial order alone, as a serial build stops at it
    if args.cc.split("=")[0] == "clang":
        bad_env = {**sp_env, "SNAKEHEAD_CLANG_FLAGS": (sp_env.get("SNAKEHEAD_CLANG_FLAGS", "") + " -include snakehead_cache_test_missing.h").strip()}
        r = subprocess.run([str(args.snakehead), "build", str(src), "--cc", args.cc, "--build-dir", str(work / "build-fail"), "-v",
                            "-j", "3", *form], capture_output=True, text=True, env=bad_env)
        reported = r.stderr.count("snakehead_cache_test_missing.h' file not found")
        lines = cache_lines(r.stdout)
        good = r.returncode != 0 and reported == 1 and len(lines) == 1 and lines[0].startswith(RUNTIME)
        rows.append(f"| every compile fails, -j 3 | {'the first failure alone' if good else 'NOT AS SERIAL'} | | |")
        if not good:
            failed += 1
            print(f"FAIL a failing build with -j 3: exit status {r.returncode}, {reported} errors, stdout {lines}\n{r.stderr}")
    print("\n".join(rows))
    if not args.keep:
        shutil.rmtree(work, ignore_errors=True)
    print("\nThe cache rebuilt what it should." if not failed else f"\n**{failed} step(s) differ.**")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
