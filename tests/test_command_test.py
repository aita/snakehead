# SPDX-License-Identifier: MIT
"""`snakehead test` and `snakehead test --native` (docs/design/test-native.md): the tests of tests/tested run on the
register VM, and against the release build's compiled C++.

    python tests/test_command_test.py [--snakehead EXE] [--native | --vm] [--dev]

CPython is the oracle: it calls the same functions, one process a file. A test that passes here passes there; one that
fails here fails there, with the same report. What is neither is refused: REFUSED has each, with what the refusal says,
so none is left out in silence, nor one that a test caught. The tests of tests/traps are each for something in which typed
code differs from CPython's: pytest's verdict is the one expected, in its order and with its one process for all files, by a
few lines of CPython here and by pytest itself where it is installed. Then what a build that was made does when a file changes, and
what is an error before any build.
"""
from __future__ import annotations

import argparse
import importlib.util
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

from oracle import require_oracle

ROOT = Path(__file__).resolve().parent.parent
HERE = ROOT / "tests" / "tested"

# test: what its refusal says, on the VM and against the compiled C++ (None: the test runs there, as under CPython)
BOTH = {
    "test_async": "a generator that says not what it yields",
    "test_bad": "it does not compile as a module that is loaded",
    "test_setup": "setup_function() is not run around the tests yet",
    "test_probed": "module 'inv' has no attribute '_unnamed' that a loaded module can use",
    "test_instance": "setting the attribute 'other' of a 'Box', which keeps its attributes in fixed places",
    "test_fixture": "it takes arguments (tmp_path), and there are no fixtures yet",
    "test_yields": "it is a generator function",
    "TestBox": "a class of tests is not run yet",
    "test_made": "it is not a function or a class that the file defines",
    "test_sort": "typed code changes this list, which it takes as list[int]: it would change a copy",
    "test_generic": "module 'shop' has no attribute 'first' that a loaded module can use",
    "test_caught_in_typed_code": "expected Item, got NoneType: a hint says the type, which CPython does not look at",
    "test_setfunc": "'only_tests' of the module 'shop' cannot be replaced",
}
REFUSED = {
    "vm": {**BOTH,
           "test_counts": "a dict[str, int] read by dynamic code is not supported yet",
           "test_setmethod": "setting the attribute 'total' of a 'type'",
           "test_field": "a dict[str, int] read by dynamic code is not supported yet",
           "test_method": "a dict[str, int] read by dynamic code is not supported yet",
           "test_swallowed_method": "a dict[str, int] read by dynamic code is not supported yet"},
    "native": {**BOTH,
               "test_counts": "'counts' that a loaded module can use: its result is of type dict[str, int]",
               "test_setmethod": "an attribute of a 'type' does not run on the C++ path yet",
               "test_setvar": "'RATE' of the module 'shop' cannot be set by a loaded module in a program compiled to C++",
               "test_swallowed": "'LIMIT' of the module 'inv' cannot be set by a loaded module in a program compiled to C++",
               "test_field": "reading the attribute 'words' of a 'Tally' does not run on the C++ path yet",
               "test_method": "the method Tally.add() does not run on the C++ path yet",
               "test_swallowed_method": "the method Tally.add() does not run on the C++ path yet"},
}

# (its verdicts, one a line: the name, then a failure's report, its frames without the harness's and the carets)
CPYTHON = """
import importlib, sys, traceback, types
sys.path[:0] = [sys.argv[1], sys.argv[1] + "/tests"]
sys.stdout = sys.stderr
def report(name, e):
    parts = [p for p in traceback.format_exception(e) if "<string>" not in p and "importlib" not in p]
    print(repr((name, "".join(parts))), file=sys.__stdout__)
try:
    m = importlib.import_module(sys.argv[2])
except BaseException as e:
    report(sys.argv[2], e)
else:
    for name, f in list(vars(m).items()):
        if name.startswith("test_") and isinstance(f, types.FunctionType):
            try:
                f()
            except BaseException as e:
                report(name, e)
            else:
                print(repr((name, "")), file=sys.__stdout__)
"""

failures: list[str] = []


def check(ok: bool, what: str) -> None:
    if not ok:
        failures.append(what)
        print("FAIL " + what)


def plain(report: str) -> str:
    """A traceback without what differs between the two: a path's directories, and CPython's carets"""
    lines = [re.sub(r'File ".*[/\\]', 'File "', line) for line in report.splitlines()]
    return "\n".join(line for line in lines if not re.fullmatch(r"\s*[~^]+\s*", line))


def oracle(name: str) -> dict[str, str]:
    r = subprocess.run([sys.executable, "-B", "-c", CPYTHON, str(HERE), name], capture_output=True, text=True, encoding="utf-8", timeout=60)
    if r.returncode != 0:
        sys.exit(f"CPython: {name}: {r.stderr}")
    return {n: plain(t) for n, t in map(eval, r.stdout.splitlines())}


TRAPS = ROOT / "tests" / "traps"
# those that are refused: on both, on the VM alone, against the C++ alone
TRAPS_BOTH = {"test_seen", "test_not_seen", "test_changed_by_test", "test_changed_after", "test_changed_by_call", "test_inside", "test_inner",
              "test_in_dict", "test_length", "test_loop", "test_kept_twice", "test_kept_twice_seen", "test_loop_with_change", "test_unpacked", "test_sum", "test_text", "test_slice", "test_sorted", "test_same_tuple", "test_no_tuple",
              "test_too_large", "test_too_large_in_list", "test_property", "test_no_property", "test_set_on_class", "test_set_on_object",
              "test_factory_of_dict", "test_static_method", "test_class_method", "test_lambda", "Tests"}
for _name in ["setattr", "setattr_computed", "dict_item", "dict_update", "vars_item", "call_setattr", "object_setattr", "has_dict", "mro", "class_dict", "function_defaults",
              "module_vars"]:
    TRAPS_BOTH |= {f"test_{_name}", f"test_{_name}_raises"}
TRAPS_REFUSED = {"vm": TRAPS_BOTH, "native": TRAPS_BOTH | {"test_value", "test_no_value", "test_value_given", "test_no_value_given"}}
# those whose verdict is the other one: an int or a bool given where the program's hint says float or int is one from then on, the
# language's own rule for typed code (docs/usage.md, "Tests")
TRAPS_RULE = {"test_shown_as_float", "test_bool_for_int"}
# (as pytest: all files are imported, in its order, and then their tests run)
PYTEST = """
import importlib, sys, types
sys.path.insert(0, ".")
modules = []
for f in sys.argv[1:]:
    d, _, n = f.rpartition("/")
    sys.path.insert(0, d or ".")
    modules.append((f, importlib.import_module(n.removesuffix(".py"))))
def run(f, name, x):
    try:
        x()
    except BaseException:
        print(f, name, "FAILED")
    else:
        print(f, name, "PASSED")
for f, m in modules:
    for name, x in list(vars(m).items()) * getattr(m, "__test__", True):
        if name.startswith("test") and isinstance(x, types.FunctionType):
            run(f, name, x)
        elif name.startswith("Test") and "__init__" not in vars(x) and getattr(x, "__test__", True):
            for n in vars(x):
                if n.startswith("test"):
                    run(f, name, getattr(x(), n))
"""
TRAP_FILES = ["test_beside.py", "tests/sub/more/test_none.py", "tests/sub/state_test.py", "tests/test_classes.py", "tests/test_identity.py", "tests/test_lists.py",
              "tests/test_numbers.py", "tests/test_off.py", "tests/test_state.py"]


def traps_oracle(here: Path) -> list[tuple[str, str, str]]:
    def lines(*args: str) -> str:
        env = {**os.environ, "PYTHONPATH": "."}
        return subprocess.run([sys.executable, "-B", *args], cwd=here, capture_output=True, text=True, encoding="utf-8", timeout=60, env=env).stdout

    want = [(a, b, c) for a, b, c in map(str.split, lines("-c", PYTEST, *TRAP_FILES).splitlines())]
    if importlib.util.find_spec("pytest") is not None:
        out = lines("-m", "pytest", "-v", "--no-header", "-p", "no:cacheprovider")
        real = [(m[1], m[2], m[3]) for m in re.finditer(r"^(\S+\.py)::(\w+)\S* (PASSED|FAILED)", out, re.MULTILINE)]
        check(real == want, f"pytest itself says another thing: {sorted(set(real) ^ set(want))}\n{out[-1500:]}")
    return want


def compare_traps(mode: str, output: str, want: list[tuple[str, str, str]]) -> None:
    got = []
    file = ""
    for line in output.splitlines():
        if line in TRAP_FILES:
            file = line
        elif m := re.match(r"(ok|FAILED|refused) +(\w+)", line):
            got.append((file, m[2], m[1]))
    check([g[:2] for g in got] == [w[:2] for w in want], f"{mode}: other tests, or in another order: {[g[:2] for g in got]}")
    for (_, name, verdict), (_, _, there) in zip(got, want):
        flip = name in TRAPS_RULE
        expected = "refused" if name in TRAPS_REFUSED[mode] else "ok" if (there == "PASSED") != flip else "FAILED"
        check(verdict == expected, f"{mode}: {name} of the traps: {verdict}, not {expected}\n{output[output.find(name):][:600]}")
    check(all(f in output.splitlines() for f in TRAP_FILES), f"{mode}: a file is not named")


# What CPython's dir() has of each kind of thing, asked for by its name in a test of its own, and by that test's negation: it is
# there or refused, never missed
NAMES = ROOT / "tests" / "names"
THINGS = {"object": "app.Plain(1)", "type": "app.Plain", "function": "app.push", "method": "app.Plain(1).push", "module": "app", "exception": "app.Bad(1)", "exception_type": "app.Bad",
          "dataclass": "app.Data()", "dataclass_type": "app.Data", "enum": "app.Color.RED", "enum_type": "app.Color"}
ASK = """
import sys
sys.path.insert(0, ".")
import app
for kind, thing in %r.items():
    x = eval(thing)
    for name in sorted(set(dir(x)) | (set(dir(type(x))) if isinstance(x, type) else set())):
        print(kind, name)
"""


def names(snakehead: Path, tmp: Path, mode: str, options: list[str]) -> None:
    here = tmp / f"names_{mode}"
    shutil.copytree(NAMES, here, ignore=shutil.ignore_patterns("build", "__pycache__"))
    r = subprocess.run([sys.executable, "-B", "-c", ASK % THINGS], cwd=here, capture_output=True, text=True, encoding="utf-8", timeout=60)
    if r.returncode != 0:
        sys.exit(f"CPython: tests/names: {r.stderr}")
    asked = [line.split() for line in r.stdout.splitlines()]
    text = "import app\n"
    for i, (kind, name) in enumerate(asked):
        for word, claim in (("has", ""), ("has_not", "not ")):
            text += f"\n\ndef test_{word}_{i}():\n    assert {claim}hasattr({THINGS[kind]}, {name!r})\n"
        # (one that is not asked for, but read)
        if not name.startswith("__"):
            text += f"\n\ndef test_reads_{i}():\n    try:\n        getattr({THINGS[kind]}, {name!r})\n    except AttributeError:\n        raise AssertionError from None\n"
    for thing in ("app.push", "app.Plain(1)", "app.Plain", "app", "local"):
        text += f"\n\ndef test_sets_{thing.replace('.', '_').replace('(1)', '_object')}():\n    f = {thing}\n    try:\n        f.calls = 0\n    except AttributeError:\n        raise AssertionError from None\n"
    text += "\n\ndef local():\n    pass\n\n\ndef test_has_no_such_name():\n    assert not hasattr(app.Plain(1), 'nope') and not hasattr(app, 'nope') and not hasattr(app.push, 'nope')\n"
    text += "\n\ndef test_has_name_that_is_not_there():\n    assert hasattr(app.Plain(1), 'name') or hasattr(app.Plain(1), 'args')\n"
    (here / "test_names.py").write_text(text, encoding="utf-8")
    code, output = run(snakehead, here, "app.py", *options)
    got = {m[2]: m[1] for m in re.finditer(r"^(ok|FAILED|refused) +(\w+)", output, re.MULTILINE)}
    check(len(got) == text.count("\ndef test_"), f"{mode}: names: {len(got)} verdicts\n{output[-1500:]}")
    if not got:
        return
    for i, (kind, name) in enumerate(asked):
        check(got.get(f"test_has_{i}") in ("ok", "refused") and got.get(f"test_reads_{i}", "ok") in ("ok", "refused") and got.get(f"test_has_not_{i}") in ("FAILED", "refused"),
              f"{mode}: {name} of a {kind}: {got.get(f'test_has_{i}')}, {got.get(f'test_reads_{i}')}, {got.get(f'test_has_not_{i}')} by its negation")
    check(all(v in ("ok", "refused") for n, v in got.items() if n.startswith("test_sets_")), f"{mode}: {[(n, v) for n, v in got.items() if n.startswith('test_sets_')]}")
    check(got.get("test_has_no_such_name") == "ok" and got.get("test_has_name_that_is_not_there") == "FAILED", f"{mode}: names that nothing has")


Verdicts = dict[str, tuple[str, str]]


def verdicts(output: str) -> dict[str, Verdicts]:
    """Of each file, each test's verdict and what is said of it"""
    files: dict[str, Verdicts] = {}
    now: Verdicts = {}
    name = ""
    for line in output.splitlines():
        if re.fullmatch(r"tests[/\\]test_\w+\.py", line):
            now = files.setdefault(Path(line).stem, {})
            name = ""
        elif m := re.fullmatch(r"(ok|FAILED|refused) +(\w+)(?: \(the file\))?(?:: (.*))?", line):
            name = m[2]
            now[name] = (m[1], m[3] or "")
        elif re.fullmatch(r"\d+ passed, \d+ failed, \d+ refused", line) or line.startswith("note: "):
            name = ""
        elif name and now[name][0] == "FAILED":
            now[name] = ("FAILED", now[name][1] + line + "\n")
    return files


def run(snakehead: Path, cwd: Path, *args: str) -> tuple[int, str]:
    r = subprocess.run([str(snakehead), "test", *args], cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, encoding="utf-8", timeout=900)
    return r.returncode, r.stdout


def compare(output: str, refused: dict[str, str]) -> None:
    files = verdicts(output)
    check(set(files) == {p.stem for p in (HERE / "tests").glob("test_*.py")}, f"the files: {sorted(files)}")
    seen = set()
    for file, tests in files.items():
        want = {} if file in refused else oracle(file)
        for name in want:
            check(name in tests or file in tests, f"{file}: nothing is said of {name}")
        for name, (verdict, said) in tests.items():
            seen.add(name)
            if name in refused:
                check(verdict == "refused" and refused[name] in said, f"{name}: refused with {refused[name]!r}, not {verdict} {said!r}")
            elif verdict == "refused":
                check(False, f"{name} is refused: {said}")
            else:
                check(plain(said) == want.get(name), f"{name}: {verdict}\n--- here\n{plain(said)}\n--- CPython\n{want.get(name)}")
    check(set(refused) <= seen, f"not seen: {sorted(set(refused) - seen)}")


def main() -> int:
    ap = argparse.ArgumentParser(description=(__doc__ or "").splitlines()[0])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--native", action="store_true", help="against the compiled C++ alone")
    ap.add_argument("--vm", action="store_true", help="on the VM alone")
    ap.add_argument("--dev", action="store_true", help="--native with the dev profile, which builds faster")
    args = ap.parse_args()
    require_oracle("test_command_test")
    snakehead = args.snakehead.resolve()
    with tempfile.TemporaryDirectory() as tmp:
        here = Path(tmp) / "p"
        shutil.copytree(HERE, here, ignore=shutil.ignore_patterns("build", "__pycache__"))
        for mode in ["vm"] * (not args.native) + ["native"] * (not args.vm):
            options = [] if mode == "vm" else ["--native"] + ["--dev"] * args.dev
            code, output = run(snakehead, here, "app.py", "--continue-on-collection-errors", *options)   # (test_top raises)
            before = len(failures)
            check(code == 1, f"{mode}: exit status {code}\n{output[-3000:]}")
            compare(output, REFUSED[mode])
            check("conftest" not in output, f"{mode}: a note on a conftest.py that is not there")
            check(("held by reference" in output or "holds by reference" in output) == (mode == "native"), f"{mode}: the note on the build")
            # a changed test builds no C++; one file that passes gives 0
            objects = {p: p.stat().st_mtime_ns for p in (here / "build").rglob("*.o")}
            good = here / "tests" / "test_good.py"
            good.write_text(good.read_text() + "\n\ndef test_more():\n    assert inv.boom(2) == 2\n")
            start = time.monotonic()
            code, output = run(snakehead, here, "app.py", "tests/test_good.py", *options)
            took = time.monotonic() - start
            check(code == 0 and "ok       test_more" in output and "2 passed, 0 failed, 0 refused" in output, f"{mode}: a changed test: {code}\n{output}")
            check(objects == {p: p.stat().st_mtime_ns for p in (here / "build").rglob("*.o")}, f"{mode}: a changed test compiled C++")
            # a private name that no test file had, in one that has it
            if mode == "native":
                good.write_text(good.read_text() + "\n\ndef test_named():\n    assert inv._unnamed() == 1\n")
                code, output = run(snakehead, here, "app.py", "tests/test_good.py", *options)
                check(code == 0 and "ok       test_named" in output, f"{mode}: a private name that a test has now: {code}\n{output}")
            shutil.copy(HERE / "tests" / "test_good.py", good)
            print(f"{mode}: {'as CPython, or refused' if len(failures) == before else 'FAILED'} (a changed test: {took:.2f} s)")

        for mode in ["vm"] * (not args.native) + ["native"] * (not args.vm):
            before = len(failures)
            names(snakehead, Path(tmp), mode, [] if mode == "vm" else ["--native"] + ["--dev"] * args.dev)
            print(f"{mode}: the names of CPython's dir(): {'there, or refused' if len(failures) == before else 'FAILED'}")
        table = subprocess.run([sys.executable, str(ROOT / "tools" / "absent_names.py"), "--check"], capture_output=True, text=True, timeout=60)
        check(table.returncode == 0, table.stdout)
        traps = Path(tmp) / "traps"
        shutil.copytree(TRAPS, traps, ignore=shutil.ignore_patterns("build", "__pycache__"))
        (traps / "build").mkdir()
        (traps / "build" / "test_not_here.py").write_text("def test_never():\n    raise AssertionError\n")
        want = traps_oracle(traps)
        for mode in ["vm"] * (not args.native) + ["native"] * (not args.vm):
            options = [] if mode == "vm" else ["--native"] + ["--dev"] * args.dev
            before = len(failures)
            code, output = run(snakehead, traps, "app.py", *options)
            check(code == 1, f"{mode}: the traps: exit status {code}")
            compare_traps(mode, output, want)
            # one process for each file: each has the program's state anew
            code, output = run(snakehead, traps, "app.py", "tests/sub/state_test.py", "tests/test_state.py", "--each-file", *options)
            check([m for m in re.findall(r"^(ok|FAILED) +(\w+)", output, re.MULTILINE)] == [("ok", "test_first"), ("FAILED", "test_second"), ("FAILED", "test_third")],
                  f"{mode}: --each-file: {output}")
            # a file that raises when it is imported: no test runs, as with pytest
            raises = traps / "tests" / "test_raises.py"
            raises.write_text("import app\n\nassert app.double(1.0) == 3\n\n\ndef test_x():\n    pass\n")
            code, output = run(snakehead, traps, "app.py", "tests/test_state.py", str(raises), *options)
            check(code == 2 and "Interrupted: 1 error during collection" in output and "test_second" not in output, f"{mode}: a file that raises: {code}\n{output}")
            code, output = run(snakehead, traps, "app.py", "tests/test_state.py", str(raises), "--continue-on-collection-errors", *options)
            check(code == 1 and "test_second" in output and "FAILED   test_raises (the file)" in output, f"{mode}: --continue-on-collection-errors: {code}\n{output}")
            raises.write_text("import app\n")
            code, output = run(snakehead, traps, "app.py", str(raises), *options)
            check(code == 5, f"{mode}: no tests: exit status {code}\n{output}")
            raises.write_text("def test_x(:\n    pass\n")
            code, output = run(snakehead, traps, "app.py", "tests/test_state.py", str(raises), *options)
            check(code == 2 and "Interrupted: 1 error during collection, so no test of tests/test_state.py ran" in output and "SyntaxError: " in output and "test_raises.py, line 1" in output,
                  f"{mode}: a file that does not parse: {code}\n{output}")
            raises.unlink()
            # a process that ends: what ran then, and no silence on the rest
            (traps / "tests" / "test_ends.py").write_text("import sys\nimport app\n\n\ndef test_ends():\n    app.leave()\n\n\ndef test_after():\n    pass\n")
            if mode == "vm":
                (traps / "app.py").write_text((TRAPS / "app.py").read_text().replace("total = 0\n", "total = 0\n\n\ndef leave() -> None:\n    import os\n\n    os._exit(0)\n", 1))
                code, output = run(snakehead, traps, "app.py", "tests/test_ends.py")
                check(code == 1 and "during test_ends: what comes after it did not run" in output, f"{mode}: a process that ends: {code}\n{output}")
                shutil.copy(TRAPS / "app.py", traps / "app.py")
            (traps / "tests" / "test_ends.py").unlink()
            print(f"{mode}: the traps: {'as pytest, or refused' if len(failures) == before else 'FAILED'}")

        # errors before a build
        def error(what: str, *arguments: str, status: int = 1) -> None:
            code, output = run(snakehead, here, *arguments)
            check(code == status and what in output, f"{' '.join(arguments)}: {code}, not {what!r}\n{output}")

        error("no test file tests/none.py", "app.py", "tests/none.py", status=4)
        error("none.py: No such file or directory", "none.py")
        (here / "empty").mkdir()
        (here / "empty" / "one.py").write_text("X = 1\n")
        error("no test files (test_*.py, *_test.py) beside empty/one.py or below", "empty/one.py", status=5)
        both = "\n\ndef never(a, b):\n    return a + b\n\n\nclass Idle:\n    def wait(self, n):\n        return n\n"
        (here / "inv.py").write_text((HERE / "inv.py").read_text() + both)
        error("a test may call them: their types cannot be inferred, so they need written hints: never (./inv.py:", "app.py", "--native")
        error(", Idle.wait (./inv.py:", "app.py", "--native")
        (here / "inv.py").write_text((HERE / "inv.py").read_text())
        if not args.native:
            (here / "tests" / "conftest.py").write_text("")
            code, output = run(snakehead, here, "app.py", "tests/test_good.py")
            check(code == 0 and "note: not read: tests/conftest.py" in output, f"a conftest.py: {code}\n{output}")
            (here / "tests" / "conftest.py").unlink()
        (here / "empty" / "app.py").write_text("X = 1\n")
        (here / "empty" / "test_one.py").write_text("def test_x():\n    pass\n")
        (here / "tests" / "inv.py").write_text("X = 1\n")
        error("which is a module of the program", "app.py", "tests/test_good.py")
        (here / "tests" / "inv.py").unlink()
        (here / "inv.py").write_text((here / "inv.py").read_text() + "\n\ndef never(a, b):\n    return a + b\n")
        error("never is never called in the program, and a test may call it: its types cannot be inferred, so it needs written hints", "app.py", "--native")
        (here / "empty" / "threads.py").write_text("import threading\n\nlock = threading.Lock()\n")
        error("--native: the program imports threading, and the register VM that the tests run on has one thread", "empty/threads.py", "empty/test_one.py", "--native")
        error("--native: the register VM that the tests run on has Python's int only", "empty/app.py", "empty/test_one.py", "--native", "--int", "64")
        (here / "engine.cpp").write_text("")
        (here / "snakehead.build").write_text('build(main="engine.cpp")\n')
        error("a program with a host is not tested this way yet", "app.py")
    print("ok" if not failures else f"{len(failures)} failures")
    return 1 if failures else 0


if __name__ == "__main__":
    os.environ.pop("SNAKEHEAD_SHVM", None)
    sys.exit(main())
