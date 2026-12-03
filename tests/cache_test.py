"""The build cache (specification 7.2, 7.6): a copy of tests/cache/farm is built, edited and
built again, and each build must compile exactly the files the edit concerns (`snakehead build
--explain` prints them) and give CPython's output.

    python tests/cache_test.py [--cc clang] [--snakehead PATH] [--keep DIR] [--no-modules]

A module's object is keyed by its C++ and the interface summaries of the modules it imports,
so: an edit of a function's body recompiles that module alone; an edit of a class (whose
member functions an importer may compile a copy of) or of what a function may raise recompiles
the modules depending on it; an override in an importing module makes the base's method
virtual and so recompiles the base's module and everything depending on it; nothing changed
recompiles nothing (and does not even run the front end). A module written without hints is
keyed on the signatures inferred for it, which its callers decide: a call with a new type
recompiles it and its importers (its C++ and its summary change), while an edit that infers
the same signature recompiles it alone. The profile is part of every key: a release build
(--release) builds in its own directory beside dev's, so switching profiles compiles nothing
again, and an edit recompiles the same module in each. Other compiler flags (SNAKEHEAD_CLANG_FLAGS,
as another profile or link-time optimisation) rebuild the runtime's objects as well as the
program's. The times are printed for the record.

The compiles run in parallel (`-j`): the first build's --explain lines with `-j 1` and `-j 3`
are the same, in the same order, and a compile that fails prints what a serial build prints (the
first failure in the serial order, alone). Two builds at once into one directory (with and
without debug information, which share it) both succeed: the directory's lock runs them one
after the other, so each object is keyed as it was compiled, and a build after them finds its
cache consistent.

With --no-modules the program is built in the header form, where a module's object is keyed by
its header and source and the summaries (whose C++ interface is the header) of the modules it
includes: the same steps compile the same modules' sources (`util.cpp` for `util.cppm`).
"""
from __future__ import annotations

import argparse
import os
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FARM = ROOT / "tests" / "cache" / "farm"

# (what, edits as (file, old text, new text), the files compiled again, or None not to check)
STEPS: list[tuple[str, list[tuple[str, str, str]], set[str] | None]] = [
    ("first build", [], {"(runtime)", "animals.cppm", "chorus.cppm", "util.cppm", "farm.cppm", "farm_main.cpp"}),
    ("no change", [], set()),
    ("a function's body (util.scale)", [("util.py", "n * 2", "n * 3")], {"util.cppm"}),
    ("a function's body that adds lines (util.scale)",
     [("util.py", "    return n * 3", "    m = n * 3\n    return m")], {"util.cppm"}),
    ("a function's body in the first module (main)", [("farm.py", "scale(21))", "scale(20))")], {"farm.cppm"}),
    ("a method's body (Animal.speak)", [("animals.py", '" says hello"', '" says hi"')],
     {"animals.cppm", "chorus.cppm", "farm.cppm", "farm_main.cpp"}),
    ("an override in the first module (Dog.speak makes Animal.speak virtual)",
     [("farm.py", "# (subclasses)",
       'class Dog(Animal):\n    def speak(self) -> str:\n        return self.name + " barks"'),
      ("farm.py", 'xs = [Animal("cow"), Animal("hen")]', 'xs: list[Animal] = [Animal("cow"), Dog("rex")]')],
     {"animals.cppm", "chorus.cppm", "farm.cppm", "farm_main.cpp"}),
    ("what a function may raise (util.scale raises Negative)",
     [("util.py", "    m = n * 3\n", "    m = n * 3\n    if m < 0:\n        raise Negative()\n")],
     {"util.cppm", "farm.cppm", "farm_main.cpp"}),
    ("no change again", [], set()),
    # inference (point 6): a module without hints is keyed on the signatures inferred for it
    # (its C++ and its summary), which its callers decide
    ("util.scale written without hints (inferred as written: the same signature)",
     [("util.py", "def scale(n: int) -> int:", "def scale(n):")], {"util.cppm"}),
    ("a call with a float (util.scale inferred anew: its module and its importers)",
     [("farm.py", "scale(20))", "scale(2.5))")], {"util.cppm", "farm.cppm", "farm_main.cpp"}),
    ("no change (inferred)", [], set()),
]


RUNTIME = "compile (runtime) "


def build(snakehead: Path, cc: str, src: Path, out: Path, env: dict[str, str], form: list[str]) -> tuple[set[str], bool, str, float]:
    """One `snakehead build --explain`: the program's files compiled, whether it linked, the
    executable, the time. The runtime's units ("compile (runtime) X") are in the set as
    "(runtime)" once if any was compiled."""
    t0 = time.perf_counter()
    r = subprocess.run([str(snakehead), "build", str(src), "--cc", cc, "-o", str(out), "--explain", *form],
                       capture_output=True, text=True, env=env)
    elapsed = time.perf_counter() - t0
    if r.returncode != 0:
        raise SystemExit(f"build failed:\n{r.stdout}{r.stderr}")
    lines = r.stdout.strip().splitlines()
    compiled = {ln.split(" ", 1)[1] for ln in lines if ln.startswith("compile ") and not ln.startswith(RUNTIME)}
    if any(ln.startswith(RUNTIME) for ln in lines):
        compiled.add("(runtime)")
    linked = any(ln.startswith("link ") for ln in lines)
    return compiled, linked, lines[-1], elapsed


def explain_lines(snakehead: Path, cc: str, src: Path, out: Path, env: dict[str, str], form: list[str]) -> list[str]:
    """A first build's --explain lines, without the executable's path."""
    shutil.rmtree(out, ignore_errors=True)
    r = subprocess.run([str(snakehead), "build", str(src), "--cc", cc, "-o", str(out), "--explain", *form],
                       capture_output=True, text=True, env=env)
    if r.returncode != 0:
        raise SystemExit(f"build failed:\n{r.stdout}{r.stderr}")
    return r.stdout.strip().splitlines()[:-1]


def run_exe(exe: str) -> str:
    cmd = [os.environ.get("EMSDK_NODE") or "node", exe] if exe.endswith(".js") else [exe]
    return subprocess.run(cmd, capture_output=True, text=True).stdout


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--cc", default="clang")
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "bin" / "main.exe")
    ap.add_argument("--keep", type=Path, help="work in this directory (emptied first) and keep it")
    ap.add_argument("--no-modules", action="store_true", help="build in the header form (snakehead build --no-modules)")
    args = ap.parse_args()
    form = ["--no-modules"] if args.no_modules else []

    def named(files: set[str] | None) -> set[str] | None:
        """A module's file as this form compiles it: m.cppm, or m.cpp in the header form."""
        if files is None or not args.no_modules:
            return files
        return {f[:-len(".cppm")] + ".cpp" if f.endswith(".cppm") else f for f in files}
    work = args.keep or Path(tempfile.mkdtemp(prefix="snakehead_cache_"))
    if args.keep and work.exists():
        shutil.rmtree(work)
    shutil.copytree(FARM, work / "farm")
    src = work / "farm" / "farm.py"
    out = work / "build"
    env = {k: v for k, v in os.environ.items() if k not in ("SNAKEHEADPATH")}
    py_env = {**env, "PYTHONPATH": str(ROOT / "python")}
    failed = 0
    rows = ["| step | compiled again | link | time (s) |", "|---|---|---|---|"]

    def step(what: str, expected: set[str] | None, env: dict[str, str], py_env: dict[str, str],
             profile: list[str] | None = None) -> None:
        nonlocal failed
        expected = named(expected)
        compiled, linked, exe, elapsed = build(args.snakehead, args.cc, src, out, env, form + (profile or []))
        py = subprocess.run([sys.executable, str(src)], capture_output=True, text=True, env=py_env).stdout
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
        step(what, expected, env, py_env)
    # the profiles (COMPILER.md, "Build profiles"): release builds in its own directory, so it
    # compiles everything once, and switching back to dev, or to release again, compiles nothing
    everything = {"animals.cppm", "chorus.cppm", "util.cppm", "farm.cppm", "farm_main.cpp"}
    step("the release profile (--release: its own directory)", everything | {"(runtime)"}, env, py_env, ["--release"])
    step("no change (release)", set(), env, py_env, ["--release"])
    step("back to dev (its cache kept)", set(), env, py_env)
    # an edit then concerns each profile's cache on its own
    util = work / "farm" / "util.py"
    util.write_text(util.read_text(encoding="utf-8").replace("m = n * 3", "m = n * 4", 1), encoding="utf-8")
    step("a function's body (util.scale), dev", {"util.cppm"}, env, py_env)
    step("the same edit, release", {"util.cppm"}, env, py_env, ["--release"])
    # other compiler flags (SNAKEHEAD_CLANG_FLAGS, as another profile, debug information or link-time
    # optimisation would be) rebuild the runtime's objects too, not only the program's: objects
    # built with other flags are not linked together
    flags_env = {**env, "SNAKEHEAD_CLANG_FLAGS": (env.get("SNAKEHEAD_CLANG_FLAGS", "") + " -DSNAKEHEAD_CACHE_TEST_FLAG").strip()}
    step("other compiler flags (SNAKEHEAD_CLANG_FLAGS): the runtime and the program", everything | {"(runtime)"}, flags_env, py_env)
    step("no change (those flags)", set(), flags_env, py_env)
    step("the flags as before: the runtime and the program again", everything | {"(runtime)"}, env, py_env)
    # a module found through SNAKEHEADPATH (PYTHONPATH for CPython): moved out of the program's
    # directory, it is found there, and its new place is in its summary
    lib = work / "lib"
    lib.mkdir()
    shutil.move(str(work / "farm" / "util.py"), str(lib / "util.py"))
    sp_env = {**env, "SNAKEHEADPATH": str(lib)}
    step("util.py moved to a SNAKEHEADPATH directory", {"util.cppm", "farm.cppm", "farm_main.cpp"}, sp_env,
         {**py_env, "PYTHONPATH": os.pathsep.join([str(ROOT / "python"), str(lib)])})
    sp_py_env = {**py_env, "PYTHONPATH": os.pathsep.join([str(ROOT / "python"), str(lib)])}
    step("no change (SNAKEHEADPATH)", set(), sp_env, sp_py_env)
    py_out = subprocess.run([sys.executable, str(src)], capture_output=True, text=True, env=sp_py_env).stdout
    # two builds at once into one directory, with and without debug information (which share
    # it): both succeed, and the builds after them find the cache as the last one left it
    procs = [subprocess.Popen([str(args.snakehead), "build", str(src), "--cc", args.cc, "-o", str(out), *form, *extra],
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, env=sp_env)
             for extra in ([], ["--no-debug"])]
    for proc, what in zip(procs, ("with debug information", "without")):
        stdout, stderr = proc.communicate()
        got = run_exe(stdout.strip().splitlines()[-1]) if proc.returncode == 0 else None
        if got != py_out:
            failed += 1
            print(f"FAIL two builds at once, the one {what}: exit status {proc.returncode}, output {got!r}\n{stderr}")
    step("after two builds at once (with and without debug information)", None, sp_env, sp_py_env)
    step("no change after them", set(), sp_env, sp_py_env)
    # the parallel build (-j) prints as the serial one does
    serial = explain_lines(args.snakehead, args.cc, src, work / "build-j1", sp_env, form + ["-j", "1"])
    parallel = explain_lines(args.snakehead, args.cc, src, work / "build-j3", sp_env, form + ["-j", "3"])
    rows.append(f"| a first build with -j 1 and with -j 3 | {'the same --explain lines' if serial == parallel else 'DIFFERENT'} | | |")
    if serial != parallel:
        failed += 1
        print(f"FAIL -j 3 printed {parallel}, -j 1 {serial}")
    # a compile that fails: every unit fails (a header clang does not find), and the build prints
    # the first failure of the serial order alone, as a serial build stops at it
    if args.cc.split("=")[0] == "clang":
        bad_env = {**sp_env, "SNAKEHEAD_CLANG_FLAGS": (sp_env.get("SNAKEHEAD_CLANG_FLAGS", "") + " -include snakehead_cache_test_missing.h").strip()}
        r = subprocess.run([str(args.snakehead), "build", str(src), "--cc", args.cc, "-o", str(work / "build-fail"), "--explain",
                            "-j", "3", *form], capture_output=True, text=True, env=bad_env)
        reported = r.stderr.count("snakehead_cache_test_missing.h' file not found")
        lines = r.stdout.strip().splitlines()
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
