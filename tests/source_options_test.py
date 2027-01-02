# SPDX-License-Identifier: MIT
"""The compiler's options in the comment at a file's top, `# snakehead: OPTION, ...` (docs/design/source-options.md):
what each gives is what the same option gives on the command line (the C++, the image, the build directory); the errors;
which place wins; what an imported module demands; and that the formatter leaves the lines as they are.

    python tests/source_options_test.py [--snakehead PATH] [--no-build]
"""
from __future__ import annotations

import argparse
import itertools
import shutil
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

BODY = """import threading


class Node:
    def __init__(self, n: int) -> None:
        self.n = n
        self.next: Node | None = None


shared = Node(1)


def work(n: int, xs: list[int]) -> int:
    total = 0
    for i in range(n):
        total += xs[i % len(xs)] * i
        shared.n = total
    return total


def main() -> None:
    t = threading.Thread(target=work, args=(10, [1, 2, 3]))
    t.start()
    t.join()
    print(work(10, [1, 2, 3]), shared.n, 3**7)


if __name__ == "__main__":
    main()
"""

# The words of the comment, and the command line's options that say the same: the C++ is that of the latter
SAME_CPP = [
    ("int=64", ["--config=build.int=64"]),
    ("int=32", ["--config=build.int=32"]),
    ("int=native", ['--config=build.int="native"']),
    ("threads=racy", ['--config=build.threads="racy"']),
    ("cxx-modules", ["--config=build.cxx-modules=true"]),
    ("no-eager-free", ["-X", "no-eager-free"]),
    ("assert-ranges", ["-X", "assert-ranges"]),
    ("host-threads", ["-X", "host-threads"]),
    ("host-shares", ["-X", "host-shares"]),
    ("host-enters", ["-X", "host-enters"]),
    ("int=native, cxx-modules,assert-ranges", ['--config=build.int="native"', "--config=build.cxx-modules=true", "-X", "assert-ranges"]),
    ("mode=python", ["--mode=python"]),
]

# A file's text, options, and what the answer says (an error, or where the options are from; "\0": from its start)
SAID = [
    ("# snakehead: pedantik\n", [], "1:14: error: there is no option pedantik: did you mean pedantic?"),
    # what an option was called before 0.5
    ("# snakehead: no-bigint\n", [], "1:14: error: there is no option no-bigint any more: write int=native"),
    ("# snakehead: no-modules\n", [], "write cxx-modules=off"),
    ("# snakehead: libs=system\n", [], "write c-libs=system"),
    ("# snakehead: kind=bundle\n", [], "write vm, standalone"),
    ("# snakehead: kind=native\n", [], "there is no option kind any more: leave it out"),
    ("# snakehead: no-cpython-diff-warnings\n", [], "write cpython-diff-warnings=off"),
    ("x = 1\n", ["PROJECT", "[build]\nbigint = false"], "there is no bigint in [build]"),
    ("x = 1\n", ["PROJECT", '[build]\nkind = "bundle"'], "there is no kind in [build]"),
    ("x = 1\n", ["PROJECT", '[build]\nstandalone = true'], "standalone goes with vm = true"),
    ("x = 1\n", ["PROJECT", '[build]\nvm = true\ntarget = "wasm"'], "vm and target: a program is an image for the VM, or compiled to C++"),
    ("x = 1\n", ["--report=options", "PROJECT", '[build]\nthreads = "racy"\ngc = "mini"'], "threads=racy                 snakehead.toml\ngc=mini                      snakehead.toml\n"),
    ("# snakehead: something\n", [], "1:14: error: there is no option something\n"),
    ("# snakehead: mode=python, --pedantic\n", [], "1:27: error: an option has no dashes in this comment: write pedantic"),
    ("# snakehead: gc=big\n", [], "1:14: error: gc takes mini, incremental, generational or default, not big"),
    ("# snakehead: gc\n", [], "1:14: error: gc takes a value: gc=mini, gc=incremental, gc=generational or gc=default"),
    ("# snakehead: threads=always\n", [], "1:14: error: threads takes racy or atomic, not always"),
    ("# snakehead: hash-seed=x\n", [], "1:14: error: hash-seed takes a number, 0 to 4294967295, not x"),
    ("# snakehead: hash-seed=4294967296\n", [], "1:14: error: hash-seed takes a number, 0 to 4294967295, not 4294967296"),
    ("# snakehead: hash-seed\n", [], "1:14: error: hash-seed takes a value: hash-seed=N, a number, 0 to 4294967295"),
    ("# snakehead: hash-seed=5\n", ["--report=options"], "hash-seed=5                  program.py:1\n"),
    ("# snakehead: hash-seed=5\n", ["--report=options", "--config=build.hash-seed=6"], "hash-seed=6                  --config\n"),
    ("x = 1\n", ["--report=options", "PROJECT", '[build]\nhash-seed = 7'], "hash-seed=7                  snakehead.toml\n"),
    ("x = 1\n", ["PROJECT", '[build]\nhash-seed = "random"'], "hash-seed in [build] takes a number, 0 to 4294967295"),
    ("# snakehead: cxx-modules=yes\n", [], "1:14: error: cxx-modules takes on or off, not yes"),
    ("# snakehead: int=native\n# snakehead: int=64\n", [], "2:14: error: int=64 contradicts int=native of line 1"),
    ("# snakehead: pedantic, pedantic=off\n", [], "1:24: error: pedantic=off contradicts pedantic\n"),
    ("# snakehead: release\n", [], "1:14: error: release is no option of the source, as the same program is built both ways: "
     "give --release on the command line, or write profile = \"release\" in [build] of snakehead.toml"),
    ("# snakehead: cc=clang\n", [], "1:14: error: cc is no option of the source, but of the machine or of one command"),
    ("# snakehead: mode=python, ignore[untyped]\n", [], "is about its own line: write it as a comment of its own"),
    # where it stands: after a docstring, in several lines; a repeated word says nothing new
    ('"""What it is."""\n\n# snakehead: int=native, int=native\n# snakehead: gc=mini\n', ["--report=options"], "int=native                   program.py:3\n"),
    ("# snakehead: vm, standalone, gc=mini\n", ["--report=options"], "vm                           program.py:1\nstandalone                   program.py:1\n"),
    ('"""\n# snakehead: no-such-option\n"""\n', [], "ok"),
    ('x = """\n# snakehead: no-such-option\n"""\n', [], "ok"),
    ("import sys\n# snakehead: static-cxx\n", [], "2:1: warning: this comes too late to count"),
    ("\n" * 10 + "# snakehead: static-cxx\n", [], "11:1: warning: this comes too late to count"),
    ("x = 1  # snakehead: static-cxx\n", [], "1:8: warning: this does not count: a comment with options stands on a line of its own"),
    ("#snakehead: static-cxx\n", [], "1:1: warning: this is not written as the compiler reads it"),
    ("# Snakehead: a sentence\n", ["--report=options"], "program.py: ok"),
    ("#\tsnakehead: static-cxx\n", [], "1:1: warning: this is not written as the compiler reads it"),
    ("#\u00a0snakehead: static-cxx\n", [], "1:1: warning: this is not written as the compiler reads it"),
    ("## snakehead : static-cxx\n", [], "1:1: warning: this is not written as the compiler reads it"),
    ("# snakehead static-cxx\n", [], "1:1: warning: this is not written as the compiler reads it"),
    ("# snakehead check says more\n", ["--report=options"], "program.py: ok"),
    ("# snakehead:\n", [], "1:1: warning: this names no option"),
    ("# snakehead: ignored\n", [], "there is no option ignored"),
    ("# snakehead: ignore[untyped], static-cxx\n", [], "1:1: warning: what follows ignore[...] does nothing"),
    ("# snakehead: gc mini\n", [], "an option's value stands after a =: write gc=mini"),
    ("# snakehead: static-cxx  # why\n", [], "a note cannot follow the options on their line"),
    # the comment alone counts, not what looks like it: a file that has only the plain marker is not parsed for it
    ('x = """\n# snakehead: mode=python\n"""\n', ["--report=options"], "\0program.py: ok"),
    ('"""\n# snakehead: mode=python\n"""\n', ["--report=options"], "\0program.py: ok"),
    ("import sys\n# snakehead: mode=python\n", [], "2:1: warning: this comes too late to count"),
    ("def f() -> int:\n    # snakehead: mode=python\n    return 1\nf()\n", [], "2:5: warning: this comes too late to count"),
    ("# snakehead: pedantic=off\n", ["--report=options", "PROJECT", '[lints]\npedantic = true'], "pedantic=off                 program.py:1, for that module"),
    # ignore[...] is another comment
    ("# snakehead: ignore[cpython-diff]\n", [], "ok"),
    # the command line, then the comment, then the project file
    ("# snakehead: int=64\n", ["--report=options"], "int=64                       program.py:1\n"),
    ("# snakehead: int=64\n", ["--report=options", "--config=build.int=32"], "int=32                       --config\n"),
    ("# snakehead: int=big\nassert 2**64 > 0\n", ["--report=options", "PROJECT", '[build]\nint = 32\nstatic-cxx = true'], "static-cxx                   snakehead.toml\n"),
    ("x = 1\n", ["--report=options", "PROJECT", '[build]\nprofile = "release"\n[profile.release]\nseparate-methods = true'], "separate-methods             the profile release\n"),
    ("x = 1\n", ["--report=options", "PROJECT", '[build]\nint = 32'], "int=32                       snakehead.toml\n"),
    ("# snakehead: mode=python, pedantic\nimport json\nd = json.loads('1')\nprint(d)\n", [], "[untyped]"),
    # the warnings' levels are the module's
    ("# snakehead: cpython-diff-warnings=error, int=64\nprint(2**64)\n", [], "error: differs from CPython"),
    ("# snakehead: cpython-diff-warnings=error, int=64\nprint(2**64)\n", ['--config=lints.cpython-diff="warn"'], "warning: differs from CPython"),
    ("# snakehead: cpython-diff-warnings=off, int=64\nprint(2**64)\n", ["PROJECT", '[lints]\ncpython-diff = "error"'], "ok"),
]

# What the main file says, options, what the module it imports says, and the answer
IMPORTED = [
    ("", [], "int=64", "lib.py:1:14: error: this module is written for int=64, and the program is compiled with an int of any size"),
    ("", ["--config=build.int=64"], "int=64", "ok"),
    ("int=64", [], "int=64", "ok"),
    ("int=native", [], "int=64", "ok"),   # (the machine's int has 64 bits)
    ("int=64", ['--config=build.int="big"'], "int=64", "this module is written for int=64"),
    ("int=64", [], "int=big", "this module is written for int=big, and the program is compiled with an int of 64 bits"),
    ("", [], "int=big", "ok"),
    ("", [], "threads=racy", "this module is written for threads=racy"),
    # how a program is built is the main file's to say: the module may be a program too
    ("", [], "gc=mini, target=wasm, static-cxx, assert-ranges", "ok"),
    ("", [], "gc=huge", "lib.py:1:14: error: gc takes mini"),
    ("", [], "release", "lib.py:1:14: error: release is no option of the source"),
    ("pedantic", [], "", "ok"),
]


def run(snakehead: Path, *argv: str, cwd: Path | None = None) -> subprocess.CompletedProcess[str]:
    return subprocess.run([str(snakehead), *argv], capture_output=True, text=True, encoding="utf-8", cwd=cwd, stdin=subprocess.DEVNULL)


def files(d: Path) -> dict[str, bytes]:
    return {p.relative_to(d).as_posix(): p.read_bytes() for p in sorted(d.rglob("*")) if p.is_file()}


def same_cpp(snakehead: Path, tmp: Path, job: tuple[int, str, list[str]]) -> str | None:
    """The C++ by the comment and by the command line. The comment takes a line in both, so that the places are the same."""
    k, words, options = job
    out = []
    for name, first, argv in (("comment", f"# snakehead: {words}", []), ("options", "# (no option)", options), ("neither", "# (no option)", [])):
        d = tmp / f"cpp{k}_{name}"
        d.mkdir()
        (d / "program.py").write_text(f"{first}\n{BODY}", encoding="utf-8")
        r = run(snakehead, "emit", "cpp", "program.py", "-o", "out", *argv, cwd=d)
        if r.returncode != 0:
            return f"{words} ({name}): exit {r.returncode}\n{r.stderr}"
        out.append(files(d / "out"))
    if out[0] != out[1]:
        return f"{words}: the C++ differs from that of {' '.join(options)}"
    # (some change nothing here: what they are of is not in the program)
    if out[0] == out[2] and words not in ("no-eager-free", "host-threads", "host-shares", "host-enters", "assert-ranges", "mode=python"):
        return f"{words}: the C++ is that of no option"
    return None


def said(snakehead: Path, tmp: Path, job: tuple[int, str, list[str], str]) -> str | None:
    k, text, options, want = job
    d = tmp / f"said{k}"
    d.mkdir()
    (d / "program.py").write_text(text, encoding="utf-8")
    if "PROJECT" in options:
        at = options.index("PROJECT")
        (d / "snakehead.toml").write_text(options[at + 1] + "\n", encoding="utf-8")
        options = options[:at] + options[at + 2:]
    r = run(snakehead, "check", "-X", "no-ast-compare", "program.py", *options, cwd=d)
    answer = r.stderr + r.stdout
    return None if want in "\0" + answer else f"{text!r} {options}: expected {want!r}, got (exit {r.returncode})\n{answer}"


def imported(snakehead: Path, tmp: Path, job: tuple[int, str, list[str], str, str]) -> str | None:
    k, main, options, lib, want = job
    d = tmp / f"imported{k}"
    d.mkdir()
    (d / "program.py").write_text((f"# snakehead: {main}\n" if main else "") + "import lib\nprint(lib.x)\n", encoding="utf-8")
    (d / "lib.py").write_text((f"# snakehead: {lib}\n" if lib else "") + "x = 2\nif x == 3:\n    assert False\n", encoding="utf-8")
    r = run(snakehead, "check", "-X", "no-ast-compare", "program.py", *options, cwd=d)
    answer = r.stderr + r.stdout
    return None if want in answer else f"{main!r} {options} imports {lib!r}: expected {want!r}, got (exit {r.returncode})\n{answer}"


def builds(snakehead: Path, tmp: Path) -> list[str]:
    """How a program is built, by the comment and by the options: the same directories, objects and image."""
    out = []
    body = 'print("hi", 2**70)\n'
    for name, first, options in (("comment", "# snakehead: gc=mini, static-cxx, c-libs=system, vm, standalone", []),
                                 ("options", "# (no option)", ['--config=build.gc="mini"', '--config=build.c-libs="system"', "--vm", "--standalone"])):
        d = tmp / f"build_{name}"
        d.mkdir()
        (d / "program.py").write_text(f"{first}\n{body}", encoding="utf-8")
        r = run(snakehead, "build", "program.py", *options, cwd=d)
        if r.returncode != 0:
            return [f"build ({name}): exit {r.returncode}\n{r.stderr[-1500:]}"]
        out.append((sorted(files(d / "build")), {n: b for n, b in files(d / "build").items() if not n.endswith(".txt")}))
    wrong = []
    if out[0][0] != out[1][0]:
        wrong.append(f"build: other files by the comment: {sorted(set(out[0][0]) ^ set(out[1][0]))}")
    if not out[0][1] or out[0][1] != out[1][1]:
        wrong.append("build: the program differs")
    # the form on the command line stands for all that the comment says of it; run does not ask the comment
    r = run(snakehead, "build", "program.py", "--vm", cwd=tmp / "build_comment")
    if r.stdout.replace("\\", "/").split() != ["build/bytecode/program.shbc"]:
        wrong.append(f"build --vm: {r.stdout!r} {r.stderr[-800:]}")
    r = run(snakehead, "run", "program.py", cwd=tmp / "build_comment")
    if r.stdout != f"hi {2**70}\n":
        wrong.append(f"run: {r.stdout!r} {r.stderr[-800:]}")
    return wrong


def others(snakehead: Path, tmp: Path) -> list[str]:
    """The VM, which has Python's int alone, and the formatter."""
    d = tmp / "others"
    d.mkdir()
    wrong = []
    (d / "small.py").write_text("# snakehead: int=64\nprint(1)\n", encoding="utf-8")
    (d / "main.py").write_text("print(1)\n", encoding="utf-8")
    for argv, says in ((["build", "--vm", "small.py"], "the register VM has Python's int only"),
                       (["run", "small.py"], "the register VM has Python's int only"), (["build", "--lib", "--vm", "small.py"], "a module that programs load has the int of the program that loads it")):
        r = run(snakehead, *argv, cwd=d)
        if r.returncode == 0 or says not in r.stderr:
            wrong.append(f"{' '.join(argv)}: expected {says!r}, got (exit {r.returncode})\n{r.stderr}")
    # a module that is compiled alone has its warnings' levels, by the comment too; the REPL has no warnings
    text = "def r(n: int) -> int:\n    return 0 if n == 0 else r(n - 1)\n"
    (d / "alone.py").write_text(text, encoding="utf-8")
    (d / "levels.py").write_text("# snakehead: cpython-may-diff-warnings=error\n" + text, encoding="utf-8")
    for argv, want in ((["build", "--lib", "--vm", "alone.py", '--config=lints.cpython-may-diff="error"'], "error: may differ from CPython"),
                       (["build", "--lib", "--vm", "levels.py"], "error: may differ from CPython"),
                       (["repl", "--pedantic", "main.py"], "--pedantic: the REPL gives no warnings")):
        r = run(snakehead, *argv, cwd=d)
        if r.returncode == 0 or want not in r.stderr:
            wrong.append(f"{' '.join(argv)}: expected {want!r}, got (exit {r.returncode})\n{r.stderr}")
    # (what only the C++ is built by is passed over)
    (d / "both.py").write_text("# snakehead: static-cxx, gc=mini, no-eager-free, threads=racy\nprint(1)\n", encoding="utf-8")
    for argv in (["run", "both.py"], ["build", "--vm", "both.py"]):
        r = run(snakehead, *argv, cwd=d)
        if r.returncode != 0:
            wrong.append(f"{' '.join(argv)}: exit {r.returncode}\n{r.stderr}")
    # a package's directory: its __main__.py
    (d / "pack").mkdir()
    for words, want in (("int=32", "int=32                       "), ("int=33", "__main__.py:1:14: error: int takes")):
        (d / "pack" / "__main__.py").write_text(f"# snakehead: {words}\nprint(1)\n", encoding="utf-8")
        r = run(snakehead, "check", "-X", "no-ast-compare", "--report=options", "pack", cwd=d)
        if want not in r.stdout + r.stderr:
            wrong.append(f"a package with {words}: {r.stdout}{r.stderr}")
    # an installed package's own levels: passed over where a program imports it, not where it is the program
    package = d / "site-packages" / "pack"
    package.mkdir(parents=True)
    (package / "__init__.py").write_text("", encoding="utf-8")
    (package / "part.py").write_text("# snakehead: cpython-diff-warnings=error, int=64\nBIG = 2**64\n", encoding="utf-8")
    (package / "__main__.py").write_text("# snakehead: int=64\nfrom pack.part import BIG\nprint(BIG)\n", encoding="utf-8")
    (d / "user.py").write_text("# snakehead: int=64\nfrom pack.part import BIG\nprint(BIG)\n", encoding="utf-8")
    (d / "snakehead.toml").write_text('[build]\npaths = ["site-packages"]\n', encoding="utf-8")
    for file, want in (("user.py", "warning: differs from CPython"), ("site-packages/pack", "error: differs from CPython")):
        r = run(snakehead, "check", "-X", "no-ast-compare", file, cwd=d)
        if want not in r.stderr:
            wrong.append(f"{file}: expected {want!r}, got (exit {r.returncode})\n{r.stdout}{r.stderr}")
    # annotate reads the main file's options too, of each file it is given
    (d / "whole.py").write_text("# snakehead: int=native\nimport wraps\nprint(wraps.x)\n", encoding="utf-8")
    (d / "wraps.py").write_text("# snakehead: int=native\nx = 2\n", encoding="utf-8")
    (d / "racy.py").write_text("# snakehead: threads=racy\nimport shares\nprint(shares.x)\n", encoding="utf-8")
    (d / "shares.py").write_text("# snakehead: threads=racy\nx = 2\n", encoding="utf-8")
    (d / "neither.py").write_text("import wraps\nprint(wraps.x)\n", encoding="utf-8")
    for given, code in ((["whole.py", "racy.py"], 0), (["whole.py", "neither.py"], 1)):
        r = run(snakehead, "annotate", "--check", *given, cwd=d)
        if r.returncode != code:
            wrong.append(f"annotate --check {given}: exit {r.returncode}, not {code}\n{r.stdout}{r.stderr}")
    text = '"""Doc."""\n\n# snakehead: mode=python,pedantic\n# snakehead: gc=mini ,  vm , standalone\nprint(1)\n'
    (d / "fmt.py").write_text(text, encoding="utf-8")
    run(snakehead, "fmt", "fmt.py", cwd=d)
    if (d / "fmt.py").read_text(encoding="utf-8") != text:
        wrong.append("fmt changes the lines")
    return wrong


def main() -> int:
    ap = argparse.ArgumentParser(description=(__doc__ or "").split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--no-build", action="store_true", help="not the builds, which need clang++")
    args = ap.parse_args()
    snakehead = args.snakehead.resolve()
    with tempfile.TemporaryDirectory() as name, ThreadPoolExecutor(4) as pool:
        tmp = Path(name)
        wrong: list[str | None] = [
            *pool.map(lambda j: same_cpp(snakehead, tmp, j), [(k, *c) for k, c in enumerate(SAME_CPP)]),
            *pool.map(lambda j: said(snakehead, tmp, j), [(k, *c) for k, c in enumerate(SAID)]),
            *pool.map(lambda j: imported(snakehead, tmp, j), [(k, *c) for k, c in enumerate(IMPORTED)]),
        ]
        total = len(wrong) + 2
        more = others(snakehead, tmp)
        if args.no_build or not shutil.which("clang++"):
            print("(not built: no clang++, or --no-build)")
        else:
            more += builds(snakehead, tmp)
    failed = [w for w in itertools.chain(wrong, more) if w is not None]
    for w in failed:
        print(f"FAIL {w}")
    print(f"{total - len(failed)} of {total} checks of the source's options as expected")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
