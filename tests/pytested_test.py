# SPDX-License-Identifier: MIT
"""pytest's core in `snakehead test` (docs/design/test-pytest.md): the tests of tests/pytested by the real pytest on CPython, on the
register VM and against the compiled C++, which must give each test the same name, the same place and the same outcome.

    python tests/pytested_test.py [--snakehead EXE] [--native | --vm] [--dev] [--update]

What pytest says is in tests/pytested/outcomes.txt, so that this runs where pytest is not installed too; where it is, the
file is compared with what it says now (--update writes it). REFUSED has what is refused, with what the refusal says.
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
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
HERE = ROOT / "tests" / "pytested"
OUTCOMES = HERE / "outcomes.txt"
WORDS = {"PASSED": "ok", "FAILED": "FAILED", "SKIPPED": "skipped", "XFAIL": "xfailed", "XPASS": "xpassed", "ERROR": "ERROR"}

BOTH = {"test_warns": "pytest.warns is not supported", "test_warns_not": "pytest.warns is not supported",
        "test_import": "pytest.importorskip is not supported",
        "test_shadowed_in_derived": "setting the attribute 'rate'", "test_new_name": "setting the attribute 'other'", "test_by_another_name": "setting the attribute 'limit'"}
REFUSED = {"vm": {**BOTH}, "native": {**BOTH}}
# other arguments: each with the tests that are left, by pytest again
RUNS = [*[["tests", "-k", e] for e in ["slow", "not slow and quick", "TestWords or test_quick", "words_test and (slow or QUICK)", "nothing_at_all", "sub", "TestOne and not 2", "[p"]],
        ["tests/sub"], ["tests/fixtured/sub"], ["tests/fixtured/test_order.py::TestInside"], ["tests/fixtured", "-k", "not_so or last"],
        ["tests/fixtured/test_order.py", "-x"], ["tests/test_fixture_errors.py", "-x"], ["bad/conftest_raises/a_test.py"],
        ["tests/test_classes.py::TestOne::test_first", "tests/sub/words_test.py"], ["tests/test_parametrize.py::test_two[p-0]"],
        ["tests/test_parametrize.py::test_two"], ["tests/test_classes.py::TestOuter"], ["tests/sub/words_test.py", "-x"], ["tests/test_raises.py::test_not_there"],
        *[[f"bad/{name}_test.py"] for name in ["count", "default", "ids", "raises", "skip", "twice", "unknown", "yields", "yields_in_class"]],
        ["bad/yields_in_class_test.py", "--continue-on-collection-errors"], ["bad/yields_test.py", "tests/sub/words_test.py", "--continue-on-collection-errors"],
        # an expression that is none: no test runs, as with a test that is not there
        *[["tests/sub", "-k", e] for e in ["and", "not", "a b", "(words", "words)", "a=1", "a,b", "a & b", "not not words", "()"]],
        # the order of what is asked for, and what another one has in it
        ["tests/test_classes.py::TestOne::test_second", "tests/sub/words_test.py", "tests/test_classes.py::TestOne::test_first"],
        ["tests/test_late.py::TestEnd::test_two", "tests/test_late.py::test_between", "tests/test_late.py::TestEnd::test_one"],
        ["tests/test_late.py::TestEnd::test_two", "tests/test_late.py::test_between", "tests/test_late.py::TestEnd"],
        ["tests/test_parametrize.py::test_two[p-0]", "tests/test_late.py", "tests/test_parametrize.py::test_two"], ["tests/sub/words_test.py", "tests/sub"]]

Outcomes = list[tuple[str, str]]
failures: list[str] = []


def check(ok: bool, what: str) -> None:
    if not ok:
        failures.append(what)
        print("FAIL " + what)


def by_pytest(here: Path, *args: str) -> tuple[int, Outcomes]:
    """Its status, and each test's name and outcome in its order (an error after a test that passed is one more)"""
    r = subprocess.run([sys.executable, "-B", "-m", "pytest", "-v", "--no-header", "--tb=no", "-p", "no:cacheprovider", "--color=no", *args], cwd=here,
                       env={**os.environ, "PYTHONPATH": ".", "COLUMNS": "400"}, capture_output=True, text=True, encoding="utf-8", timeout=120)
    return r.returncode, [(m[1], WORDS[m[2]]) for m in re.finditer(r"^(\S+?\.py(?:::.*?)?) (PASSED|FAILED|SKIPPED|XFAIL|XPASS|ERROR)\b", r.stdout, re.MULTILINE)]


def by_snakehead(exe: Path, here: Path, options: list[str], *args: str) -> tuple[int, Outcomes, dict[str, str], str]:
    args = tuple("--config=test.continue-on-collection-errors=true" if a == "--continue-on-collection-errors" else a for a in args)   # (a setting here)
    r = subprocess.run([str(exe), "test", "app.py", *args, *options], cwd=here, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, encoding="utf-8", timeout=900)
    out: Outcomes = []
    said: dict[str, str] = {}
    file = ""
    for line in r.stdout.splitlines():
        if re.fullmatch(r"\S+\.py", line):
            file = line
        elif m := re.fullmatch(r"(ok|FAILED|refused|skipped|xfailed|xpassed|ERROR) +(.*)", line):
            name, _, why = m[2].partition(": ")
            if name.endswith(" (the file)") and m[1] != "refused":   # (pytest names no test then)
                continue
            out.append((file + "::" + name if not name.endswith(" (the file)") else file, m[1]))
            said[out[-1][0]] = why
    return r.returncode, out, said, r.stdout


def compare(what: str, got: Outcomes, said: dict[str, str], want: Outcomes, refused: dict[str, str]) -> None:
    if [n for n, _ in got] != [n for n, _ in want]:
        check(False, f"{what}: other tests, or in another order: {sorted({n for n, _ in got} ^ {n for n, _ in want})[:12]}")
    there: dict[str, list[str]] = {}
    for name, outcome in want:
        there.setdefault(name, []).append(outcome)
    for name, outcome in got:
        why = next((w for n, w in refused.items() if name.endswith("::" + n)), None)
        expected = there[name].pop(0) if there.get(name) else "nothing"
        if why is not None:
            check(outcome == "refused" and why in said[name], f"{what}: {name}: {outcome} ({said[name]}), not refused with {why!r}")
        else:
            check(outcome == expected, f"{what}: {name}: {outcome} ({said[name][:200]}), where pytest says {expected}")


def main() -> int:
    ap = argparse.ArgumentParser(description=(__doc__ or "").splitlines()[0])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--native", action="store_true", help="against the compiled C++ alone")
    ap.add_argument("--vm", action="store_true", help="on the VM alone")
    ap.add_argument("--dev", action="store_true", help="--native with the dev profile, which builds faster")
    ap.add_argument("--update", action="store_true", help="write what pytest says to outcomes.txt")
    args = ap.parse_args()
    exe = args.snakehead.resolve()
    real = importlib.util.find_spec("pytest") is not None
    with tempfile.TemporaryDirectory() as tmp:
        here = Path(tmp) / "p"
        shutil.copytree(HERE, here, ignore=shutil.ignore_patterns("build", "__pycache__"))
        said: list[str] = []
        if real:
            for run in [["tests"], *RUNS]:
                status, outcomes = by_pytest(here, *run)
                said += [f"$ {status} " + "\t".join(run), *[f"{o}\t{n}" for n, o in outcomes]]
        if args.update:
            OUTCOMES.write_text("\n".join(said) + "\n", encoding="utf-8")
        kept = OUTCOMES.read_text(encoding="utf-8").splitlines()
        check(not real or kept == said, f"pytest says another thing than outcomes.txt: {[line for line in said if line not in kept][:8]}")
        runs: list[tuple[list[str], int, Outcomes]] = []
        for line in kept:
            if line.startswith("$ "):
                status, _, words = line[2:].partition(" ")
                runs.append((words.split("\t") if words else [], int(status), []))
            else:
                outcome, _, name = line.partition("\t")
                runs[-1][2].append((name, outcome))
        for mode in ["vm"] * (not args.native) + ["native"] * (not args.vm):
            options = [] if mode == "vm" else ["--native"] + ["--profile=dev"] * args.dev
            before = len(failures)
            for run, status, want in runs:
                got_status, got, why, output = by_snakehead(exe, here, options, *run)
                what = f"{mode} {' '.join(run)}".strip()
                compare(what, got, why, want, REFUSED[mode])
                check(got_status == status or (status == 0 and any(o == "refused" for _, o in got)), f"{what}: status {got_status}, where pytest has {status}\n{output[-800:]}")
            # a failed assert says its values, and where they differ
            _, _, _, output = by_snakehead(exe, here, options, "tests/test_asserts.py")
            for said in ("AssertionError: assert [1, 2] == [1, 3]\nAt index 1 diff: 2 != 3", "AssertionError: said by the test\nassert {'a': 1} == {'a': 2, 'b': 3}\nDiffering items:\n  'a': 1 != 2\nRight contains 1 more items: {'b': 3}",
                         "AssertionError: assert 'hello' != 'hello'", "assert <Odd: repr() raised ValueError> == <Odd: repr() raised ValueError>"):
                check(said in output, f"{mode}: an assert's message, {said!r}:\n{output[-2000:]}")
            # what pytest has and this has not yet, at a file's import: the file is refused, and says by what
            for name, line in (("fixture(params=...)", "@pytest.fixture(params=[1])\ndef x():\n    return 1\n"), ("fixture(scope='package')", '@pytest.fixture(scope="package")\ndef x():\n    return 1\n'),
                               ("mark.filterwarnings", '@pytest.mark.filterwarnings("error")\ndef test_y():\n    pass\n')):
                (here / "refused_test.py").write_text(f"import pytest\n\n\n{line}\n\ndef test_x():\n    pass\n", encoding="utf-8")
                status, got, why, output = by_snakehead(exe, here, options, "refused_test.py")
                check(status == 1 and got == [("refused_test.py", "refused")] and f"pytest.{name} is not supported by Snakehead's pytest yet" in why["refused_test.py"], f"{mode}: pytest.{name}: {output}")
            # fixtures that are pytest's or a plugin's and are not here: the test is refused, not an error
            (here / "refused_test.py").write_text("import pytest\n\n\n@pytest.fixture\ndef x(request):\n    return 1\n\n\ndef test_request(x):\n    pass\n\n\n"
                                                  "def test_monkeypatch(monkeypatch):\n    pass\n\n\ndef test_mocker(mocker):\n    pass\n\n\ndef test_fine():\n    pass\n", encoding="utf-8")
            status, got, why, output = by_snakehead(exe, here, options, "refused_test.py")
            check(status == 1 and [o for _, o in got] == ["refused", "refused", "refused", "ok"]
                  and all(f"the fixture '{n}' is not supported" in why[g[0]] for n, g in zip(("request", "monkeypatch", "mocker"), got)), f"{mode}: fixtures that are not here: {output}")
            # a conftest.py with a hook of pytest's: none of its tests runs
            (here / "hooked").mkdir()
            (here / "hooked" / "conftest.py").write_text("def pytest_configure(config):\n    pass\n", encoding="utf-8")
            (here / "hooked" / "a_test.py").write_text("def test_x():\n    pass\n", encoding="utf-8")
            status, got, why, output = by_snakehead(exe, here, options, "hooked/a_test.py")
            check(status == 1 and [o for _, o in got] == ["refused"] and "pytest_configure" in why[got[0][0]], f"{mode}: a hook: {output}")
            shutil.rmtree(here / "hooked")
            # a failure may come of what a refused test before it did not set
            (here / "refused_test.py").write_text("import app\n\n\nclass TestState:\n    count = 0\n\n    def test_sets(self):\n        assert hasattr(app, '__nope__')\n        TestState.count = 9\n\n"
                                                  "    def test_reads(self):\n        assert TestState.count == 9\n", encoding="utf-8")
            status, got, why, output = by_snakehead(exe, here, options, "refused_test.py")
            check(status == 1 and [o for _, o in got] == ["refused", "FAILED"] and why[got[1][0]] == "after a refused test, TestState::test_sets", f"{mode}: after a refused test: {output}")
            (here / "refused_test.py").unlink()
            print(f"{mode}: {'as pytest, or refused' if len(failures) == before else 'FAILED'}")
    print("ok" if not failures else f"{len(failures)} failures")
    return 1 if failures else 0


if __name__ == "__main__":
    os.environ.pop("SNAKEHEAD_SHVM", None)
    sys.exit(main())
