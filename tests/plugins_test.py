# SPDX-License-Identifier: MIT
"""The checks of a project's own (docs/plugins.md, docs/design/plugins.md): what those of tests/plugins/tools report of
tests/plugins/game.py is in game.expected (rules.py) and game_types.expected (show.py); then what a comment, an option and
the project file leave out or name, the errors, what is kept and when it is made again, and that the generated C++ is the
same with checks as without. The tree that a check is given is held against CPython's ast for programs of tests/corpus and
tests/cases, node by node (tools/same_as_ast.py).

    python tests/plugins_test.py [--snakehead PATH] [--update] [--every] [--vm]

--every: every program of the two directories, not a tenth. --vm: the checks run on the register VM instead of CPython,
and must report the same (the trees are not compared: there is no ast there).
"""
from __future__ import annotations

import argparse
import os
import re
import shutil
import subprocess
import sys
import tempfile
from collections.abc import Callable
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CASES = ROOT / "tests" / "plugins"


class Failed(Exception):
    pass


class Tester:
    def __init__(self, snakehead: Path, tmp: Path, *, vm: bool, update: bool) -> None:
        self.snakehead = snakehead.resolve()
        self.tmp = tmp
        self.vm = vm
        self.update = update

    def run(self, cwd: Path, *argv: str, cache: Path | None = None, trust: bool = True, **env: str) -> subprocess.CompletedProcess[str]:
        host = {"SNAKEHEAD_PLUGINS_ON": "vm" if self.vm else "python", "SNAKEHEAD_CACHE_DIR": str(cache or cwd / ".cache"),
                "XDG_STATE_HOME": str(self.tmp / "state"), "LOCALAPPDATA": str(self.tmp / "state")}
        if trust:
            argv = (*argv, "--trust-plugins")
        return subprocess.run([str(self.snakehead), *argv], capture_output=True, text=True, encoding="utf-8", cwd=cwd,
                              stdin=subprocess.DEVNULL, env={**os.environ, "PYTHON": sys.executable, **host, **env})

    def project(self, name: str, files: dict[str, str]) -> Path:
        d = self.tmp / name
        for f, text in files.items():
            (d / f).parent.mkdir(parents=True, exist_ok=True)
            (d / f).write_text(text, encoding="utf-8", newline="\n")
        return d

    def game(self, name: str) -> Path:
        d = self.tmp / name
        shutil.copytree(CASES, d, ignore=shutil.ignore_patterns("*.expected", "__pycache__"))
        return d


def expect(r: subprocess.CompletedProcess[str], code: int, *texts: str, without: tuple[str, ...] = ()) -> str:
    said = r.stdout + r.stderr
    missing = [t for t in texts if t not in said] + [f"(not) {t}" for t in without if t in said]
    if r.returncode != code or missing:
        raise Failed(f"{' '.join(map(str, r.args[1:]))}: expected exit {code} and {missing}, got exit {r.returncode}\n{said}")
    return said


ONE = """from snakehead import plugin


@plugin.check(tag="t.name")
def name(module, report):
    print("made of", module.name)
    for n in module.walk(plugin.Name):
        if n.id == "bad":
            report(n, "bad is a bad name")
"""


def compare(t: Tester, name: str, expected: Path, *options: str) -> None:
    d = t.game(name)
    r = t.run(d, "check", "--no-ast-compare", "game.py", *options)
    got = re.sub(r"^\.[/\\]", "", r.stderr, flags=re.M) + f"exit {r.returncode}\n"
    if t.update:
        expected.write_text(got, encoding="utf-8", newline="\n")
    elif expected.read_text(encoding="utf-8") != got:
        raise Failed(f"{expected.name}: got\n{got}")


def reports(t: Tester) -> None:
    compare(t, "reports", CASES / "game.expected")


def types(t: Tester) -> None:
    compare(t, "types", CASES / "game_types.expected", "--no-plugins=game.float-equal,game.blocking,game.title,game.words", "--plugin", "tools/show.py")


def left_out(t: Tester) -> None:
    """What a comment and an option leave out, and an ignore that silences nothing."""
    second = ONE.split("\n", 1)[1].replace("t.name", "t.other").replace("def name", "def other")
    d = t.project("left_out", {"rules.py": ONE + second, "snakehead.build": 'build(checks=["rules.py"])\n', "app.py": "bad = 1\nprint(bad)\n"})
    both = ("[t.name]", "[t.other]")
    expect(t.run(d, "check", "--no-ast-compare", "app.py"), 0, *both)
    expect(t.run(d, "check", "--no-ast-compare", "app.py", "--no-plugins"), 0, without=both + ("made of",))
    expect(t.run(d, "check", "--no-ast-compare", "app.py", "--no-plugins=t.name"), 0, "[t.other]", without=("[t.name]",))
    expect(t.run(d, "check", "--no-ast-compare", "app.py", "--no-plugins=t.nmae"), 1, "--no-plugins=t.nmae: the project's own checks are t.name, t.other")
    (d / "app.py").write_text("# snakehead: no-plugins\nbad = 1\nprint(bad)\n")
    expect(t.run(d, "check", "--no-ast-compare", "app.py"), 0, without=both + ("made of",))
    (d / "app.py").write_text("# snakehead: no-plugins=t.name, pedantic\nbad = 1\nprint(bad)  # snakehead: ignore[t.name]\n")
    expect(t.run(d, "check", "--no-ast-compare", "app.py"), 0, "[t.other]", without=("[t.name]", "unused"))
    (d / "app.py").write_text("# snakehead: no-plugins=t.name, t.other\nbad = 1\nprint(bad)\n")
    expect(t.run(d, "check", "--no-ast-compare", "app.py"), 0, without=both)
    (d / "app.py").write_text("# snakehead: no-plugins=t.nmae\nbad = 1\n")
    expect(t.run(d, "check", "--no-ast-compare", "app.py"), 1, "app.py:1:14: error: there is no check t.nmae to leave out: the project's own are t.name, t.other")
    (d / "app.py").write_text("bad = 1  # snakehead: ignore[t.nmae]\n")
    expect(t.run(d, "check", "--no-ast-compare", "app.py"), 1, "app.py:1:30: error: there is no check t.nmae to ignore")
    # (a project without checks says nothing of another's tag)
    expect(t.run(d, "check", "--no-ast-compare", "--pedantic", "app.py", "--no-plugins"), 0)
    (d / "app.py").write_text("bad = 1  # snakehead: ignore[t.name, t.other]\nx = 1  # snakehead: ignore[t.name]\n")
    expect(t.run(d, "check", "--no-ast-compare", "--pedantic", "app.py"), 1, "app.py:2:28: error: unused ignore: no t.name warning is given on this line", without=("app.py:1",))


def errors(t: Tester) -> None:
    d = t.project("errors", {"rules.py": ONE, "app.py": "print(1)\n", "sub/rules.py": ONE, "not-a-name.py": ONE,
                             "raises.py": ONE.replace('    print("made of", module.name)', '    raise KeyError("oops")'), "tag.py": ONE.replace("t.name", "name"),
                             "twice.py": ONE, "syntax.py": "def f(:\n"})
    check = ("check", "--no-ast-compare", "app.py")
    expect(t.run(d, *check, "--plugin", "none.py"), 1, "--plugin names none.py, which does not exist")
    expect(t.run(d, *check, "--plugin", "not-a-name.py"), 1, "which is not a Python file that can be imported (NAME.py)")
    expect(t.run(d, *check, "--plugin", "rules.py", "--plugin", "sub/rules.py"), 1, "two files of the project's checks have the name rules.py")
    expect(t.run(d, *check, "--plugin", "raises.py"), 1, "the check t.name failed on app.py:", "KeyError", "the project's checks could not be made: raises.py failed")
    expect(t.run(d, *check, "--plugin", "tag.py"), 1, "a check's tag is two or more names", "could not be made")
    expect(t.run(d, *check, "--plugin", "rules.py", "--plugin", "twice.py"), 1, "two checks have the tag t.name")
    expect(t.run(d, *check, "--plugin", "syntax.py"), 1, "could not be made")
    expect(t.run(d, *check, SNAKEHEAD_PLUGINS_ON="perl"), 0)
    expect(t.run(d, *check, "--plugin", "rules.py", SNAKEHEAD_PLUGINS_ON="perl"), 1, "SNAKEHEAD_PLUGINS_ON takes python or vm, not perl")
    for text, error in (('build(checks=["none.py"])', "which does not exist"), ("build(checks=1)", "checks")):
        (d / "snakehead.build").write_text(text + "\n")
        expect(t.run(d, *check), 1, error)
    (d / "snakehead.build").unlink()
    # a source names no plugin
    (d / "app.py").write_text("# snakehead: plugin=rules.py\nprint(1)\n")
    expect(t.run(d, *check), 1, "plugin is no option of the source")


def kept(t: Tester) -> None:
    """The checks are made again when the module, the plugin, what it imports or what it reads has changed, and only then."""
    rules = 'import more\nfrom snakehead import plugin\n\n\n@plugin.check(tag="t.name")\ndef name(module, report):\n    print("made of", module.name)\n' \
            '    word = plugin.read("word.txt").strip()\n    for n in module.walk(plugin.Name):\n        if n.id == word:\n            report(n, more.TEXT)\n'
    d = t.project("kept", {"tools/rules.py": rules, "tools/more.py": 'TEXT = "first"\n', "word.txt": "bad\n", "snakehead.build": 'build(checks=["tools/rules.py"])\n',
                           "app.py": "import lib\n\nbad = lib.f()\nprint(bad)\n", "lib.py": "def f() -> int:\n    return 1\n"})
    check = ("check", "--no-ast-compare", "app.py")
    expect(t.run(d, *check), 0, "made of __main__", "made of lib", "app.py:4:7: warning: first [t.name]")
    expect(t.run(d, *check), 0, "warning: first [t.name]", without=("made of",))
    (d / "app.py").write_text("import lib\n\nbad = lib.f()\nprint(bad, 1)\n")
    expect(t.run(d, *check), 0, "made of __main__", without=("made of lib",))
    # (a type of a module that did not change)
    (d / "lib.py").write_text("def f() -> str:\n    return ''\n")
    expect(t.run(d, *check), 0, "made of __main__", "made of lib")
    (d / "tools/more.py").write_text('TEXT = "second"\n')
    expect(t.run(d, *check), 0, "made of __main__", "made of lib", "warning: second")
    (d / "word.txt").write_text("lib\n")
    expect(t.run(d, *check), 0, "made of __main__", "app.py:3:7: warning: second")
    expect(t.run(d, *check, SNAKEHEAD_NO_CACHE="1"), 0, "made of lib")


def outputs(t: Tester) -> None:
    """What the program is compiled to does not depend on the checks, nor does what a command prints."""
    d = t.project("outputs", {"rules.py": ONE, "app.py": "bad = 1\nprint(bad)\n"})
    for command in (("hir", "app.py"), ("check", "--no-ast-compare", "app.py"), ("vm", "app.py", "-o", "out/a.shbc"), ("cpp", "app.py", "-o", "out")):
        found = []
        for options in ([], ["--plugin", "rules.py"]):
            shutil.rmtree(d / "out", ignore_errors=True)
            (d / "out").mkdir()
            r = t.run(d, *command, *options)
            expect(r, 0, *(["made of __main__", "[t.name]"] if options else []))
            found.append((r.stdout, {p.name: p.read_bytes() for p in (d / "out").iterdir()}))
            shutil.rmtree(d / ".cache", ignore_errors=True)
        if found[0] != found[1]:
            raise Failed(f"snakehead {' '.join(command)}: another output with checks")


def trust(t: Tester) -> None:
    """A project file's checks run once the user has said so; --plugin's without a question."""
    d = t.project("trust", {"rules.py": ONE, "snakehead.build": 'build(checks=["rules.py"])\n', "app.py": "bad = 1\n"})
    check = ("check", "--no-ast-compare", "app.py")
    refused = "Nobody has said yet that they may run: give --trust-plugins"
    expect(t.run(d, *check, trust=False), 1, refused, without=("made of",))
    expect(t.run(d, *check, "--no-plugins", trust=False), 0, without=("made of",))
    expect(t.run(d, *check, "--plugin", "rules.py", trust=False), 0, "[t.name]")
    # (kept reports are no answer, nor is the option one for the next command)
    expect(t.run(d, *check), 0, "[t.name]")
    expect(t.run(d, *check, trust=False), 1, refused)
    (d / "app.py").write_text("# snakehead: trust-plugins\nbad = 1\n")
    expect(t.run(d, *check, trust=False), 1, "trust-plugins is no option of the source")
    (d / "app.py").write_text("bad = 1\n")
    if sys.platform == "win32":
        return   # (no pseudo-terminal there)
    import pty
    def answer(cwd: Path, text: str) -> tuple[int, str]:
        env = {**os.environ, "PYTHON": sys.executable, "SNAKEHEAD_PLUGINS_ON": "vm" if t.vm else "python",
               "SNAKEHEAD_CACHE_DIR": str(cwd / ".cache"), "XDG_STATE_HOME": str(d / "state")}
        ours, theirs = pty.openpty()
        os.write(ours, text.encode())
        p = subprocess.Popen([str(t.snakehead), *check], cwd=cwd, stdin=theirs, stdout=theirs, stderr=theirs, env=env)
        os.close(theirs)
        said = b""
        while True:
            try:
                part = os.read(ours, 4096)
            except OSError:
                break   # (its other end is closed)
            if not part:
                break
            said += part
        os.close(ours)
        return p.wait(), said.decode()
    other = t.project("trust_other", {"rules.py": ONE, "snakehead.build": 'build(checks=["rules.py"])\n', "app.py": "bad = 1\n"})
    question = "Run them, now and from now on in this project?"
    for cwd, text, code, asked, ran in ((d, "\n", 1, True, False), (d, "n\n", 1, True, False), (d, "y\n", 0, True, True),
                                        (d, "", 0, False, True), (other, "n\n", 1, True, False)):
        got, said = answer(cwd, text)
        if (got, question in said, "[t.name]" in said) != (code, asked, ran):
            raise Failed(f"trust, answered {text!r}: exit {got}\n{said}")


def same_tree(t: Tester, every: bool) -> None:
    programs = sorted((ROOT / "tests" / "corpus").glob("*.py")) + sorted((ROOT / "tests" / "cases").glob("*.py"))
    programs = programs if every else programs[::10]
    cache = t.tmp / "trees"
    def one(p: Path) -> tuple[bool, str]:
        r = t.run(ROOT, "check", "--no-ast-compare", "--plugin", "tests/plugins/tools/same_as_ast.py", str(p.relative_to(ROOT)), cache=cache)
        wrong = "[test.same-as-ast]" in r.stderr or "could not be made" in r.stderr
        return bool(re.search(r": \d+ nodes, [1-9]", r.stderr)), r.stderr if wrong else ""
    with ThreadPoolExecutor(os.cpu_count() or 2) as pool:
        found = list(pool.map(one, programs))
    wrong = [text for _, text in found if text]
    if wrong:
        raise Failed("\n".join(wrong[:5]))
    # (the rest are programs that are refused)
    if sum(1 for made, _ in found if made) < len(programs) * 3 // 4:
        raise Failed("most of the programs were given no tree")


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--update", action="store_true", help="rewrite the .expected files")
    ap.add_argument("--every", action="store_true", help="hold the trees of every program against ast's")
    ap.add_argument("--vm", action="store_true", help="make the checks on the register VM")
    args = ap.parse_args()
    failed = 0
    with tempfile.TemporaryDirectory() as tmp, ThreadPoolExecutor(3) as pool:
        t = Tester(args.snakehead, Path(tmp), vm=args.vm, update=args.update)
        parts: list[Callable[[Tester], None]] = [reports, types, left_out, errors, kept, outputs, trust]
        jobs = [(p.__name__, pool.submit(p, t)) for p in parts]
        if not args.vm:
            jobs.append(("same_tree", pool.submit(same_tree, t, args.every)))
        for name, job in jobs:
            try:
                job.result()
            except Failed as e:
                print(f"FAIL {name}: {e}")
                failed += 1
    print("plugins_test: " + (f"{failed} failed" if failed else "ok"))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
