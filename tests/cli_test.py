# SPDX-License-Identifier: MIT
"""Errors that are not of a place in a program (a missing file, an unknown toolchain) print as
every user error does: `WHERE: error: MESSAGE`, WHERE "snakehead" when no file is concerned.

    python tests/cli_test.py [--snakehead PATH]
"""
from __future__ import annotations

import argparse
import json
import os
import platform
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

CASES = [
    (["check", "tests/no_such_program.py"], "snakehead: error: tests/no_such_program.py: No such file or directory"),
    (["build", "tests/corpus/aobench.py", "--cc", "no_such_toolchain"], "snakehead: error: unknown toolchain no_such_toolchain"),
    # no interrupt checks only under a host: a stand-alone program keeps them
    (["build", "tests/corpus/aobench.py", "--config=build.interrupt-checks=false"],
     "snakehead: error: interrupt-checks = false in [build] is of a program under a host (main or runner in [host] "
     "of snakehead.toml): a stand-alone program keeps its interrupt checks (SPEC.md 4.6)"),
    (["build", "tests/corpus/aobench.py", "--pgo", "--vm"],
     "snakehead: error: --pgo is of a program compiled to C++: --vm compiles none"),
    # the VM refuses the int it does not have, and what is of compiled C++ alone
    (["run", "tests/corpus/aobench.py", '--config=build.int="native"'],
     "snakehead: error: the register VM has Python's int only: int = 64, 32 or \"native\" in [build] of the project file "
     "is of programs compiled to C++"),
    (["run", "tests/corpus/aobench.py", "--release"],
     "snakehead: error: --release is of a program compiled to C++, and `snakehead run` uses the VM: write snakehead run --native --release"),
    (["run", "tests/ffi/args.py"],
     "tests/ffi/args.py:7:1: error: import of _tiny: the VM has no snakehead.ffi: `snakehead run --native tests/ffi/args.py` compiles it to C++"),
    (["test", "tests/corpus/aobench.py", "--profile=dev"], "snakehead: error: --profile=dev is of compiled C++: give it with test --native"),
    (["build", "tests/corpus/aobench.py", "--", "x"],
     "snakehead: error: build runs nothing, so it takes no arguments after --: they are for --pgo, or for snakehead run"),
    # the profiles are options of build and run (--release, --profile dev), not files
    (["run", "--native", "tests/corpus/aobench.py", "--release", "--profile=dev", "--cc", "no_such_toolchain"],
     "snakehead: error: unknown toolchain no_such_toolchain"),
    (["build", "tests/corpus/aobench.py", "--release", '--config=profile.release.cpu="a b"'],
     "snakehead: error: cpu takes a processor's name (x86-64-v3, native, baseline), not \"a b\""),
    # a WebAssembly report needs the program's .wasm beside its .js
    (["symbolize", "build/wasm/no_such_program.js"], "snakehead: error: build/wasm/no_such_program.wasm: No such file or directory"),
    # an error of a whole file: a program built with a generated main needs an entry point
    # (snakehead check accepts a module without one; it writes nothing)
    (["emit", "cpp", "tests/rejects/modules/lib/helpers.py"],
     "tests/rejects/modules/lib/helpers.py: error: no entry point: add `if __name__ == \"__main__\": main()`, "
     "or entry or main in [host] of snakehead.toml"),
    # the header form includes the hosts as headers: a host given as a C++ module needs modules
    (["emit", "cpp", "tests/hosts/reentry/reentry.py", "--config=build.cxx-modules=false"],
     "snakehead: error: the host API host that reentry.py imports is a C++ module: the header form "
     "(the default, cxx-modules = false in [build], or --cc gcc) needs its host API as a header (__cpp_header__)"),
]

# What is wrong with the command line itself: exit status 2, what is wrong, and where to read on
WRONG = [
    ([], "usage: snakehead COMMAND FILE [options]"),
    (["buidl", "x.py"], "snakehead: there is no command buidl: did you mean build?"),
    (["vm", "x.py", "--run"], "snakehead: there is no command vm any more: snakehead run FILE runs a program on the VM, "),
    (["cpp", "x.py"], "snakehead: there is no command cpp any more: write snakehead emit cpp FILE"),
    (["check"], "snakehead check: it needs a FILE"),
    (["check", "x.py", "y.py"], "snakehead check: one FILE, and y.py is another (what a program is given follows --)"),
    (["run", "x.py", "--relaese"], "snakehead run: there is no option --relaese: did you mean --release?"),
    (["run", "x.py", "-z"], "snakehead run: there is no option -z"),
    (["check", "x.py", "-v", "-q"], "snakehead check: --verbose and --quiet: one or the other"),
    (["check", "x.py", "--color=red"], "snakehead check: --color takes auto, always or never, not red"),
    (["check", "x.py", "--release"], "snakehead check: --release is no option of check, but of run, build or test"),
    (["check", "x.py", "--shvm", "/shvm"], "snakehead check: there is no option --shvm: it is a setting of the project file (docs/options.md), for once --config 'vm.path=\"/shvm\"'"),
    (["run", "x.py", "--pgo"], "snakehead run: --pgo is no option of run, but of build"),
    (["run", "x.py", "-o", "y"], "snakehead run: -o is no option of run, but of build, merge-pgo, prebuild or emit"),
    (["emit", "cpp", "x.py", "--jobs", "2"], "snakehead emit: --jobs is no option of emit, but of run, build, test or prebuild"),
    (["build", "x.py", "--config=profile.release.opt-level=2"], "snakehead build: --config profile.release.opt-level=2: opt-level in [profile.release] takes 0 (quick to compile), 3 (for speed) or \"s\" (for size)"),
    # settings of the project file, which were options: what --config says instead
    (["build", "x.py", "--int", "64"], "snakehead build: there is no option --int: it is a setting of the project file (docs/options.md), for once --config build.int=64"),
    (["build", "x.py", "--release", "--no-debug"], "snakehead build: there is no option --no-debug: it is a setting of the project file (docs/options.md), for once --config 'profile.dev.debug=\"none\"'"),
    (["check", "x.py", "--untyped-warnings=warn"], "snakehead check: there is no option --untyped-warnings: it is a setting of the project file (docs/options.md), for once --config 'lints.untyped=\"warn\"'"),
    (["test", "x.py", "--each-file"], "snakehead test: there is no option --each-file: it is a setting of the project file (docs/options.md), for once --config test.each-file=true"),
    (["build", "x.py", "--explain"], "snakehead build: there is no option --explain any more: write --verbose"),
    (["build", "x.py", "--dev"], "snakehead build: there is no option --dev any more: write --profile=dev"),
    (["check", "x.py", "--project", "a.toml"], "snakehead check: there is no option --project any more: write --manifest-path"),
    (["build", "x.py", "--pedantic=no"], "snakehead build: --pedantic takes on or off, not no"),
    (["build", "x.py", "--release=yes"], "snakehead build: --release takes no value"),
    (["build", "x.py", "-j", "0"], "snakehead build: --jobs takes a number of jobs, not 0"),
    (["check", "x.py", "--report=efects"], "snakehead check: --report takes effects, ranges, values, rewrites, escapes, bounds, relations, types, options, "
     "or several with commas, not efects"),
    # the options before 0.5, by their names now
    (["build", "x.py", "--kind=bundle"], "snakehead build: there is no option --kind any more: write --vm --standalone"),
    (["run", "x.py", "--kind=native"], "snakehead run: there is no option --kind any more: write --native"),
    (["check", "x.py", "--no-bigint"], "snakehead check: there is no option --no-bigint any more: write --config 'build.int=\"native\"'"),
    (["check", "x.py", "--show-inferred"], "snakehead check: there is no option --show-inferred any more: write --report=types"),
    (["check", "x.py", "--no-untyped-warnings"], "snakehead check: there is no option --no-untyped-warnings any more: write --config 'lints.untyped=\"off\"'"),
    # those for work on the compiler are apart
    (["check", "x.py", "--no-ast-compare"], "snakehead check: --no-ast-compare is written -X no-ast-compare: it is for work on the compiler"),
    (["check", "x.py", "-X", "pedantic"], "snakehead check: -X pedantic is written --pedantic"),
    (["check", "x.py", "-X", "certificates"], "snakehead check: -X certificates takes a file"),
    (["check", "x.json", "-X", "from-hir"], "snakehead check: -X from-hir is no option of check, but of run, build or emit"),
    (["emit", "x.py"], "snakehead emit: it writes cpp, hir or ast, not x.py"),
    (["emit", "ast", "x.py", "--pedantic"], "snakehead emit: ast takes no options"),
]


def words(snakehead: Path) -> int:
    """The command line itself: its errors, and --help, which names every option that a command takes."""
    failed = 0

    def run(*argv: str) -> subprocess.CompletedProcess[str]:
        return subprocess.run([str(snakehead), *argv], capture_output=True, text=True, encoding="utf-8", stdin=subprocess.DEVNULL)

    for argv, want in WRONG:
        r = run(*argv)
        first = r.stderr.split("\n")[0]
        if r.returncode != 2 or r.stdout or not (first == want or want.endswith(", ") and first.startswith(want)) or argv and r.stderr.count("\n") != 2:
            print(f"FAIL snakehead {' '.join(argv)}: expected {want!r}, got exit {r.returncode}, {r.stderr!r}")
            failed += 1
    general, every = run("--help"), run("--list")
    everyday = [ln.split()[0] for ln in general.stdout.split("\n\n")[1].splitlines()]
    commands = [ln.split()[0] for ln in every.stdout.splitlines()]
    if general.returncode != 0 or general.stderr or everyday != ["run", "build", "check", "test", "repl", "fmt"] or every.returncode != 0 or len(commands) != 12 or not set(everyday) < set(commands):
        print(f"FAIL --help, --list: exit {general.returncode}, {every.returncode}, {everyday}, {commands}, {general.stderr!r}")
        failed += 1
    with tempfile.TemporaryDirectory() as tmp:
        wrong, right = Path(tmp) / "wrong.py", Path(tmp) / "right.py"
        wrong.write_text('x: int = "a"\n', encoding="utf-8")
        right.write_text("print(1)\n", encoding="utf-8")
        for argv, out, err in ((["check", str(right)], f"{right}: ok\n", ""), (["check", "-q", str(right)], "", ""), (["run", "-q", str(right)], "1\n", ""),
                               (["check", str(wrong)], "", f"{wrong}:1:10: error: expected int, got str\n"),
                               (["check", "--color=always", str(wrong)], "", f"{wrong}:1:10: \033[1;31merror:\033[0m expected int, got str\n")):
            r = run(*argv)
            if (r.stdout, r.stderr) != (out, err):
                print(f"FAIL snakehead {' '.join(argv)}: {r.stdout!r}, {r.stderr!r}")
                failed += 1
    for command in commands:
        r, same = run(command, "--help"), run("--help", command)
        if r.returncode != 0 or r.stderr or not r.stdout.startswith(f"usage: snakehead {command}") or same.stdout != r.stdout:
            print(f"FAIL {command} --help: exit {r.returncode}, {r.stdout[:200]!r}, {r.stderr!r}")
            failed += 1
        if long := [ln for ln in r.stdout.splitlines() if len(ln) > 110]:
            print(f"FAIL {command} --help: {long[0]!r} is long")
            failed += 1
        # each option that it lists is one that the command takes
        for option in re.findall(r"^  (--[a-z-]+)", r.stdout, re.M):
            said = run(command, option + "=1", "--help").stderr   # (--help: nothing is run)
            if "is no option of" in said or "there is no option" in said:
                print(f"FAIL {command} --help lists {option}: {said!r}")
                failed += 1
    internal = run("--help", "internal")
    if internal.returncode != 0 or "from-hir" not in internal.stdout:
        print(f"FAIL --help internal: exit {internal.returncode}, {internal.stdout!r}")
        failed += 1
    return failed


def small(snakehead: Path) -> int:
    """opt-level = "s" in [profile.release]: the release for size has a directory of its own, and `snakehead cpp`
    says it to a build by other means (runtime/mcu/build.py); --config overrides the project file."""
    with tempfile.TemporaryDirectory() as tmp:
        src = Path(tmp) / "hi.py"
        src.write_text('def main() -> None:\n    print("hi")\n\n\nif __name__ == "__main__":\n    main()\n')
        (Path(tmp) / "snakehead.toml").write_text('[profile.release]\nopt-level = "s"\n')
        said = []
        for i, options in enumerate(([], ["--config=profile.release.opt-level=3"])):
            r = subprocess.run([str(snakehead), "emit", "cpp", str(src), "-o", f"{tmp}/{i}", *options], capture_output=True, text=True, stdin=subprocess.DEVNULL)
            said.append(r.returncode == 0 and "// size: small" in (Path(tmp) / str(i) / "hi_main.cpp").read_text())
        if said != [True, False]:
            print(f"FAIL size: snakehead cpp with opt-level = \"s\" in [profile.release], then with opt-level = 3: {said}")
            return 1
        if shutil.which("clang++"):
            r = subprocess.run([str(snakehead), "run", "--native", str(src), "--release", "--build-dir", f"{tmp}/build"], capture_output=True, text=True, stdin=subprocess.DEVNULL)
            if r.stdout != "hi\n" or not list(Path(tmp, "build").glob("*-release-small/hi.exe")):
                print(f"FAIL size: exit {r.returncode}, {r.stdout!r}, {r.stderr[-1500:]}")
                return 1
    return 0


def cpu(snakehead: Path) -> int:
    """cpu in [profile.release]: such a release has a directory of its own; --config overrides the project file."""
    if not shutil.which("clang++") or platform.machine() not in ("x86_64", "AMD64"):
        return 0
    with tempfile.TemporaryDirectory() as tmp:
        src = Path(tmp) / "hi.py"
        src.write_text('def main() -> None:\n    print("hi")\n\n\nif __name__ == "__main__":\n    main()\n')
        # (a level that every machine of the last ten years has)
        (Path(tmp) / "snakehead.toml").write_text('[profile.release]\ncpu = "x86-64-v2"\n')
        for options, directory in (([], "*-release-x86-64-v2"), (['--config=profile.release.cpu="baseline"'], "*-release"), (['--config=profile.release.cpu="native"'], "*-release-native")):
            r = subprocess.run([str(snakehead), "run", "--native", str(src), "--release", "--build-dir", f"{tmp}/build", *options], capture_output=True, text=True, stdin=subprocess.DEVNULL)
            if r.stdout != "hi\n" or not list(Path(tmp, "build").glob(directory + "/hi.exe")):
                print(f"FAIL cpu {options}: exit {r.returncode}, {r.stdout!r}, {r.stderr[-1500:]}")
                return 1
    return 0


def fma(snakehead: Path) -> int:
    """fma = true in [build]: a product and a sum of one expression are rounded once in the program's own modules, in a method of a header
    too, and not in the standard ones; the C++ and its lines are else as without it. The VM rounds twice, and GCC is refused."""
    with tempfile.TemporaryDirectory() as tmp:
        t = Path(tmp)
        (t / "point.py").write_text("class P:\n    def __init__(self, a: float) -> None:\n        self.a = a\n\n"
                                    "    def f(self, b: float, c: float) -> float:\n        return self.a * b + c\n")
        (t / "app.py").write_text("import statistics\nimport sys\nfrom point import P\n\n\ndef f(a: float, b: float, c: float) -> float:\n    return a * b + c\n\n\n"
                                  "def g(a: float, b: float, c: float) -> float:\n    d = a * b\n    return d + c\n\n\n"
                                  "x = len(sys.argv) / 10\nprint(f(x, 10.0, -1.0) != 0, P(x).f(10.0, -1.0) != 0, g(x, 10.0, -1.0) != 0)\n"   # (not constants: clang folds those)
                                  "print(statistics.fmean([0.1, 0.2, 0.7]), statistics.correlation([1.0, 2.0, 4.0], [0.1, 0.3, 0.2]))\n")

        def run(*argv: str) -> subprocess.CompletedProcess[str]:
            return subprocess.run([str(snakehead), *argv], capture_output=True, text=True, cwd=t, stdin=subprocess.DEVNULL)
        for form in ("false", "true"):
            for on in ("false", "true"):
                r = run("emit", "cpp", "app.py", "-q", f"--config=build.cxx-modules={form}", f"--config=build.fma={on}", "-o", f"{form}-{on}")
                if r.returncode != 0:
                    print(f"FAIL fma: emit cpp: {r.stderr}")
                    return 1
            for plain in (t / f"{form}-false").iterdir():
                with_it = (t / f"{form}-true" / plain.name).read_text()
                own = plain.name.split(".")[0] in ("app", "point") and plain.suffix in (".hpp", ".cpp", ".cppm") and plain.name != "app_main.cpp"
                if with_it.replace("  SNK_FMA_ON", "").replace("SNK_FMA_OFF\n", "") != plain.read_text() or own != ("SNK_FMA_ON" in with_it):
                    print(f"FAIL fma: {form}, {plain.name}")
                    return 1
        refused = run("build", "app.py", "--cc", "gcc", "--config=build.fma=true")
        if refused.returncode != 1 or "GCC has no such switch" not in refused.stderr:
            print(f"FAIL fma with gcc: exit {refused.returncode}, {refused.stderr!r}")
            return 1
        has = platform.machine() in ("arm64", "aarch64") or Path("/proc/cpuinfo").exists() and " fma " in Path("/proc/cpuinfo").read_text()
        if not shutil.which("clang++") or not has:
            return 0
        cpu = ["--config=profile.release.cpu='native'", "--release"]
        want = subprocess.run([sys.executable, "app.py"], capture_output=True, text=True, cwd=t).stdout
        for what, argv, out in (("the VM", ["run", "app.py"], want), ("without it", ["run", "--native", "app.py", *cpu], want),
                                ("with it", ["run", "--native", "app.py", *cpu], want.replace("False False", "True True", 1))):
            r = run(*argv, *([] if what == "without it" else ["--config=build.fma=true"]))
            if r.stdout != out:
                print(f"FAIL fma, {what}: {r.stdout!r}, not {out!r}; {r.stderr[-1500:]}")
                return 1
    return 0


def pgo(snakehead: Path) -> int:
    """build --pgo: a run with the arguments, whose output is not the command's, and a build of its own; none from a run that fails."""
    if not shutil.which("clang++"):
        return 0
    with tempfile.TemporaryDirectory() as tmp:
        src = Path(tmp) / "hi.py"
        src.write_text('import sys\n\nprint("args", sys.argv[1:])\nif sys.argv[1] == "bad":\n    sys.exit(3)\n')
        runs = [("--pgo", ["ok", "2"], 0), ("--pgo", ["bad"], 1)]
        # (LLVM's BOLT, where there is one: a package of its own)
        if sys.platform == "linux" and any(shutil.which(f"llvm-bolt{v}") for v in ("", "-18", "-19", "-20", "-21")):
            runs.append(("--bolt", ["ok", "3"], 0))
        for how, args, code in runs:
            r = subprocess.run([str(snakehead), "build", how, str(src), '--config=profile.release.debug="none"', "--build-dir", f"{tmp}/build", "--", *args],
                               capture_output=True, text=True, stdin=subprocess.DEVNULL)
            if "--bolt needs" in r.stderr:   # (of another version than clang's)
                print("skip --bolt: " + r.stderr.strip())
                continue
            if "--pgo needs" in r.stderr:
                on_ci = sys.platform == "linux" and "GITHUB_ACTIONS" in os.environ   # (ci.yml installs it)
                print(("FAIL" if on_ci else "skip") + " --pgo: " + r.stderr.strip())
                return int(on_ci)
            exe = r.stdout.strip()
            good = r.returncode == code and f"args {args}" in r.stderr
            if code == 0:
                good = good and exe.endswith("-release-pgo/hi.exe") and subprocess.run([exe, "x"], capture_output=True, text=True).stdout == "args ['x']\n"
            else:
                good = good and exe == "" and "the training run ended with exit status 3" in r.stderr
            if not good:
                print(f"FAIL {how} {args}: exit {r.returncode}, {r.stdout!r}, {r.stderr[-1500:]}")
                return 1
    return 0


def version(snakehead: Path) -> int:
    """`snakehead --version` names the release that snakehead.opam does."""
    r = subprocess.run([str(snakehead), "--version"], capture_output=True, text=True, cwd=ROOT, stdin=subprocess.DEVNULL)
    opam = (ROOT / "snakehead.opam").read_text(encoding="utf-8")
    want = next(line for line in opam.splitlines() if line.startswith("version:")).split('"')[1]
    if r.returncode != 0 or r.stdout.strip() != f"snakehead {want}":
        print(f"FAIL --version: exit {r.returncode}, {r.stdout!r}, snakehead.opam {want!r}")
        return 1
    return 0


def quiet_build(snakehead: Path) -> int:
    """A build of main.py (the C++ module snk_u_main; __snk_u_main before, a name clang
    reserves) prints no compiler warning."""
    if not shutil.which("clang++"):
        return 0
    with tempfile.TemporaryDirectory() as tmp:
        r = subprocess.run([str(snakehead), "build", "tests/modules/entry/main.py", "--cc", "clang", "--build-dir", tmp],
                           capture_output=True, text=True, cwd=ROOT, stdin=subprocess.DEVNULL)
    if r.returncode != 0 or "warning" in r.stderr:
        print(f"FAIL a build of main.py: exit {r.returncode}, stderr: {r.stderr}")
        return 1
    return 0


def other_source_map(snakehead: Path) -> int:
    """A traceback's source lines come from the .snkmap of the same build alone: with another build's beside the program, or a damaged
    one, there are none, as without the file."""
    if not shutil.which("clang++"):
        return 0
    text = "def f(n: int) -> int:\n    return 10 // n\n\n\nprint(f(0))\n"
    with tempfile.TemporaryDirectory() as tmp:
        program = Path(tmp) / "mapped.py"
        said: dict[str, str] = {}

        def run(what: str) -> None:
            said[what] = subprocess.run([str(exe)], capture_output=True, text=True).stderr

        def build(source: str) -> Path:
            program.write_text(source, encoding="utf-8")
            r = subprocess.run([str(snakehead), "build", str(program), "--cc", "clang", "-o", str(Path(tmp) / "out")],
                               capture_output=True, text=True, stdin=subprocess.DEVNULL)
            return Path(r.stdout.strip().splitlines()[-1]) if r.returncode == 0 else Path(tmp) / "none"

        exe = build(text)
        table = exe.with_suffix(".snkmap")
        if not table.is_file():
            print("FAIL a build has no .snkmap beside it")
            return 1
        run("own")
        first = table.read_bytes()
        table.write_bytes(first.replace(b"10 // n", b"11 // n"))
        run("changed")
        table.unlink()
        run("none")
        build("# a line more\n" + text)
        run("built again")
        table.write_bytes(first)
        run("the one before")
    lines = {what: "return 10 // n" in t for what, t in said.items()}
    want = {"own": True, "changed": False, "none": False, "built again": True, "the one before": False}
    if lines != want or said["changed"] != said["none"] or 'line 3, in f' not in said["the one before"]:
        print(f"FAIL the source lines of another build's .snkmap: {said}")
        return 1
    return 0


def ast_compare_paths(snakehead: Path) -> int:
    """`snakehead check -X ast-compare` compares each file's tree with CPython's in one process, which reads the
    files' paths one to a line: a path with U+2028, U+0085 or a form feed (which str.splitlines()
    splits at) is compared like any other."""
    failed = 0
    for name in ("a\u2028b.py", "a\u0085b.py", "a\x0cb.py"):
        with tempfile.TemporaryDirectory() as tmp:
            src = Path(tmp) / name
            try:
                src.write_text("def main() -> None:\n    print(1)\n\n\nif __name__ == \"__main__\":\n    main()\n", encoding="utf-8")
            except OSError:
                continue   # (the file system does not take the name)
            r = subprocess.run([str(snakehead), "check", "-X", "ast-compare", str(src)], capture_output=True, text=True, cwd=ROOT,
                               stdin=subprocess.DEVNULL)
        if r.returncode != 0 or "not compared with CPython" in r.stderr:
            print(f"FAIL snakehead check of {name!r}: exit {r.returncode}, stderr: {r.stderr!r}")
            failed += 1
    # a module the compiler makes (a typed module's Enums, for dynamic code) is in no file to compare
    program = ROOT / "tests" / "modules" / "enum_dynamic" / "enum_dynamic.py"
    r = subprocess.run([str(snakehead), "check", "-X", "ast-compare", str(program)], capture_output=True, text=True, cwd=ROOT, stdin=subprocess.DEVNULL)
    if r.returncode != 0 or "not compared with CPython" in r.stderr:
        print(f"FAIL snakehead check of {program.name}: exit {r.returncode}, stderr: {r.stderr!r}")
        failed += 1
    # without the option there is no comparison, nor a python that would make one
    with tempfile.TemporaryDirectory() as tmp:
        for option, noted in ((None, False), ("no-ast-compare", False), ("ast-compare", True)):
            r = subprocess.run([str(snakehead), "check", *(["-X", option] if option else []), str(program)], capture_output=True, text=True, cwd=ROOT,
                               stdin=subprocess.DEVNULL, env={**os.environ, "PATH": tmp})
            if r.returncode != 0 or ("not compared with CPython" in r.stderr) != noted:
                print(f"FAIL snakehead check {option} without a python: exit {r.returncode}, stderr: {r.stderr!r}")
                failed += 1
    return failed


def invalid_utf8_source(snakehead: Path) -> int:
    """A source that is not valid UTF-8 is an error as in CPython, in a string and in a
    comment, whatever the command; a byte order mark and valid non-ASCII text are not. A surrogate
    (ED A0 80) is CPython's error in a string and in a comment alike (CPython 3.14 rejects every
    invalid byte in a comment, when it compiles a file, imports one or runs it as `python file.py`;
    the one exception is a script whose only content is a single comment line, which `python
    file.py` runs and an import rejects: Snakehead rejects it too)."""
    bad = [
        ("string", b'def main() -> None:\n    print("bad \xff")\n', 2, "\\xff"),
        ("comment", b"# \xc3\xa9\n# fine\n# bad \xe3\x81\n", 3, "\\xe3"),
        ("overlong", b"x: int = 1  # \xc0\xaf\n", 1, "\\xc0"),
        ("surrogate", b'x = "\xed\xa0\x80"\n', 1, "\\xed"),
        ("surrogate_comment", b"# \xed\xa0\x80\nx = 1\n", 1, "\\xed"),   # CPython rejects it too
    ]
    failed = 0
    with tempfile.TemporaryDirectory() as tmp:
        for name, data, line, byte in bad:
            src = Path(tmp) / f"{name}.py"
            src.write_bytes(data)
            for command in (["check"], ["emit", "cpp"], ["fmt"]):
                r = subprocess.run([str(snakehead), *command, str(src)], capture_output=True, text=True, cwd=ROOT,
                                   stdin=subprocess.DEVNULL)
                want = f"{name}.py:{line}:1: error: Non-UTF-8 code starting with '{byte}' on line {line}"
                if r.returncode == 0 or want not in r.stderr:
                    print(f"FAIL snakehead {command[0]} of invalid UTF-8 ({name}): expected {want!r}, got {r.stderr!r}")
                    failed += 1
        good = Path(tmp) / "good.py"
        good.write_bytes(b'\xef\xbb\xbf# caf\xc3\xa9\nx: str = "\xe3\x81\x82"\n')
        r = subprocess.run([str(snakehead), "check", str(good)], capture_output=True, text=True, cwd=ROOT,
                           stdin=subprocess.DEVNULL)
        if r.returncode != 0:
            print(f"FAIL snakehead check of valid UTF-8 with a byte order mark: {r.stderr!r}")
            failed += 1
    return failed


def object_collisions(snakehead: Path) -> int:
    """Two units that would write one object file are refused, in both the module and the header
    form: the linker would drop one (a source basename twice, or a module named <program>_main
    beside the entry point)."""
    if not shutil.which("clang++"):
        return 0
    failed = 0
    with tempfile.TemporaryDirectory() as tmp:
        t = Path(tmp)
        (t / "a").mkdir()
        (t / "b").mkdir()
        (t / "snakehead.toml").write_text('[host]\nmain = "main.cpp"\nsources = ["a/util.cpp", "b/util.cpp"]\n',
                                           encoding="utf-8")
        (t / "main.cpp").write_text("int one();\nint two();\nint main() { return one() + two(); }\n", encoding="utf-8")
        (t / "a/util.cpp").write_text("int one() { return 1; }\n", encoding="utf-8")
        (t / "b/util.cpp").write_text("int two() { return 2; }\n", encoding="utf-8")
        (t / "prog.py").write_text("def f() -> int:\n    return 1\n", encoding="utf-8")
        r = subprocess.run([str(snakehead), "build", "prog.py", "--cc", "clang", "--build-dir", str(t / "out")],
                           capture_output=True, text=True, cwd=t, stdin=subprocess.DEVNULL)
        if r.returncode == 0 or "same object file" not in r.stderr:
            print(f"FAIL two host sources named util.cpp: exit {r.returncode}, {r.stderr!r}")
            failed += 1
    with tempfile.TemporaryDirectory() as tmp:
        t = Path(tmp)
        (t / "hello.py").write_text(
            "from hello_main import f\n\n\ndef main() -> None:\n    print(f())\n\n\n"
            "if __name__ == \"__main__\":\n    main()\n", encoding="utf-8")
        (t / "hello_main.py").write_text("def f() -> int:\n    return 42\n", encoding="utf-8")
        r = subprocess.run([str(snakehead), "build", "hello.py", "--cc", "clang", "--config=build.cxx-modules=true", "--build-dir", str(t / "out")],
                           capture_output=True, text=True, cwd=t, stdin=subprocess.DEVNULL)
        if r.returncode == 0 or "same object file" not in r.stderr:
            print(f"FAIL a module named hello_main beside the entry point: exit {r.returncode}, {r.stderr!r}")
            failed += 1
    return failed


def metadata(snakehead: Path) -> int:
    """importlib.metadata finds a package's directory beside the program that runs from its source, as CPython does."""
    program = ROOT / "tests" / "metadata" / "dynmetadata.py"
    want = subprocess.run([sys.executable, program.name], capture_output=True, text=True, cwd=program.parent, stdin=subprocess.DEVNULL).stdout
    failed = 0
    for options in ([], ["--native"]):
        r = subprocess.run([str(snakehead), "run", *options, program.name], capture_output=True, text=True, cwd=program.parent, stdin=subprocess.DEVNULL)
        if r.returncode != 0 or r.stdout != want or not want:
            print(f"FAIL importlib.metadata {options}: exit {r.returncode}\n{r.stdout}{r.stderr}")
            failed += 1
    return failed


def mode_option(snakehead: Path) -> int:
    """--mode=python and the project file's mode in [build] take every module of the program as dynamic code that does not say
    its mode itself; not the standard library's. A build made with it is made again without it."""
    failed = 0
    refused = "error: expected int, got str"

    def run(want: str, *argv: str, ok: bool = True) -> None:
        nonlocal failed
        r = subprocess.run([str(snakehead), *argv], capture_output=True, text=True, cwd=t, stdin=subprocess.DEVNULL)
        if want not in r.stdout + r.stderr or (r.returncode == 0) != ok:
            print(f"FAIL snakehead {' '.join(argv)}: expected {want!r}, got exit {r.returncode}, {r.stdout + r.stderr!r}")
            failed += 1

    with tempfile.TemporaryDirectory() as tmp:
        t = Path(tmp)
        (t / "app.py").write_text("import json\n\nimport lib\n\n\ndef mixed(x):\n    y = x\n    y = \"s\"\n    y = [y]\n    return [x, y]\n\n\n"
                                  "print(mixed(1), lib.mixed(2), json.dumps([1, \"a\"]))\n", encoding="utf-8")
        (t / "lib.py").write_text("def mixed(x):\n    y = 0\n    y = \"t\"\n    y = [y]\n    return [x, y]\n", encoding="utf-8")
        run("app.py:8:5: " + refused, "check", "app.py", ok=False)
        run("app.py: ok", "check", "app.py", "--mode=python")
        run("app.py:8:5: " + refused, "check", "app.py", "--mode=snakehead", ok=False)
        run("--mode takes snakehead or python, not dynamic", "check", "app.py", "--mode=dynamic", ok=False)
        run("mode=system is not in this version yet: a module is written in snakehead or python", "check", "app.py", "--mode=system", ok=False)
        run("there is no option --dynamic any more: write --mode=python", "check", "app.py", "--dynamic", ok=False)
        run("", "annotate", "app.py", "--check", "--mode=python")
        for name, command in (("cpp", ["emit", "cpp"]), ("vm", ["build", "--vm"]), ("hir", ["emit", "hir"])):
            run("", *command, "app.py", "--mode=python", "-o", str(t / f"out.{name}"))
        marked = [m["name"] for m in json.loads((t / "out.hir").read_text(encoding="utf-8"))["modules"] if m["dynamic"]]
        if "lib" not in marked or "app" not in marked or "json._scan" in marked:   # (a typed module of the library's)
            print(f"FAIL --mode=python: the dynamic modules are {marked}")
            failed += 1
        if shutil.which("clang++"):
            run("[1, ['s']] [2, ['t']] [1, \"a\"]", "run", "--native", "app.py", "--mode=python")
            run(refused, "run", "app.py", ok=False)
        (t / "snakehead.toml").write_text('[build]\nmode = "python"\n', encoding="utf-8")
        run("app.py: ok", "check", "app.py")
        app = (t / "app.py").read_text(encoding="utf-8")
        (t / "app.py").write_text("# snakehead: mode=snakehead\n" + app, encoding="utf-8")
        run("app.py:9:5: " + refused, "check", "app.py", "--mode=python", ok=False)
    return failed


THREAD_AT_EXIT = """from threading import Thread


def spins() -> None:
    n = 1
    while n > 0:
        n = n % 1000 + 1


def main() -> None:
    Thread(target=spins).start()
    print("started")


if __name__ == "__main__":
    main()
"""


def interrupted_at_exit(snakehead: Path) -> int:
    """Ctrl+C while the program waits, its main at an end, for its threads: it ends, as CPython's does."""
    if not shutil.which("clang++") or sys.platform == "win32":
        return 0
    with tempfile.TemporaryDirectory() as tmp:
        t = Path(tmp)
        (t / "spins.py").write_text(THREAD_AT_EXIT, encoding="utf-8")
        r = subprocess.run([str(snakehead), "build", "spins.py", "--cc", "clang", "--build-dir", str(t / "out")],
                           capture_output=True, text=True, cwd=t, stdin=subprocess.DEVNULL)
        if r.returncode != 0:
            print(f"FAIL a build of a program whose thread goes on: {r.stderr}")
            return 1
        p = subprocess.Popen([str(t / r.stdout.split("\n")[-2])], stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        try:
            time.sleep(1.0)
            p.send_signal(signal.SIGINT)
            out, err = p.communicate(timeout=30)
        except subprocess.TimeoutExpired:
            p.kill()
            print("FAIL Ctrl+C while the program waits for its threads: it goes on")
            return 1
    if p.returncode != 0 or out != "started\n" or not err.startswith("Exception ignored while joining a thread in _thread._shutdown():"):
        print(f"FAIL Ctrl+C while the program waits for its threads: exit {p.returncode}, {out!r}, {err!r}")
        return 1
    return 0


SLEEPER = """import time


def main() -> None:
    print("started")
    try:
        time.sleep(20)
        print("slept")
    except KeyboardInterrupt:
        print("woken")


main()
"""


def interrupted_sleep(snakehead: Path) -> int:
    """Ctrl+C during time.sleep(): it ends there and then, inside its try."""
    if not shutil.which("clang++") or sys.platform == "win32":
        return 0
    with tempfile.TemporaryDirectory() as tmp:
        t = Path(tmp)
        (t / "sleeps.py").write_text(SLEEPER, encoding="utf-8")
        r = subprocess.run([str(snakehead), "build", "sleeps.py", "--cc", "clang", "--build-dir", str(t / "out")],
                           capture_output=True, text=True, cwd=t, stdin=subprocess.DEVNULL)
        if r.returncode != 0:
            print(f"FAIL a build of a program that sleeps: {r.stderr}")
            return 1
        p = subprocess.Popen([str(t / r.stdout.split("\n")[-2])], stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        try:
            time.sleep(1.0)
            p.send_signal(signal.SIGINT)
            out, err = p.communicate(timeout=10)
        except subprocess.TimeoutExpired:
            p.kill()
            print("FAIL Ctrl+C during time.sleep(): it sleeps on")
            return 1
    if p.returncode != 0 or out != "started\nwoken\n" or err != "":
        print(f"FAIL Ctrl+C during time.sleep(): exit {p.returncode}, {out!r}, {err!r}")
        return 1
    return 0


STATIC_CXX = """import threading
from collections import deque


def work(out: list[str], n: int) -> None:
    out.append(f"{n:>5}|{n / 7:.3f}")


def main() -> None:
    out: list[str] = []
    ts = [threading.Thread(target=work, args=(out, k)) for k in range(3)]
    for t in ts:
        t.start()
        t.join()
    print(sorted(out), deque([2**70]))
    try:
        print(out[3])
    except IndexError as e:
        print(e)


main()
"""


def static_cxx(snakehead: Path) -> int:
    """static-cxx = true in [build], and by --config: a program that needs no libstdc++.so (Linux),
    refused on macOS, which has no static C++ standard library."""
    if sys.platform == "win32":
        return 0
    want = "['    0|0.000', '    1|0.143', '    2|0.286'] deque([1180591620717411303424])\nlist index out of range\n"
    failed = 0
    with tempfile.TemporaryDirectory() as tmp:
        t = Path(tmp)
        (t / "alone.py").write_text(STATIC_CXX, encoding="utf-8")
        # a system that says it is macOS
        (t / "bin").mkdir()
        uname = t / "bin" / "uname"
        uname.write_text("#!/bin/sh\necho Darwin\n", encoding="utf-8")
        uname.chmod(0o755)
        if shutil.which("clang++"):
            r = subprocess.run([str(snakehead), "build", "alone.py", "--config=build.static-cxx=true", "--build-dir", str(t / "mac")], capture_output=True, text=True, cwd=t,
                               stdin=subprocess.DEVNULL, env=dict(os.environ, PATH=f"{t / 'bin'}{os.pathsep}{os.environ['PATH']}"))
            if r.returncode == 0 or "macOS has no static C++ standard library to link" not in r.stderr:
                print(f"FAIL static-cxx on macOS: exit {r.returncode}, {r.stderr!r}")
                failed += 1
        if not sys.platform.startswith("linux") or not shutil.which("ldd"):
            return failed
        for cc, driver in (("clang", "clang++"), ("gcc", "g++")):
            if not shutil.which(driver):
                continue
            # as the option, without it, and as the project's: the link's key tells them apart
            for how, static in (("option", True), ("none", False), ("project", True)):
                project = t / "snakehead.toml"
                project.write_text('[build]\nstatic-cxx = true\n' if how == "project" else '\n', encoding="utf-8")
                r = subprocess.run([str(snakehead), "build", "alone.py", "--cc", cc, "--build-dir", str(t / "out"), *(["--config=build.static-cxx=true"] if how == "option" else [])],
                                   capture_output=True, text=True, cwd=t, stdin=subprocess.DEVNULL)
                if r.returncode != 0:
                    print(f"FAIL static-cxx, {cc}, {how}: {r.stderr}")
                    failed += 1
                    continue
                exe = str(t / r.stdout.split("\n")[-2])
                needs = subprocess.run(["ldd", exe], capture_output=True, text=True).stdout
                ran = subprocess.run([exe], capture_output=True, text=True, stdin=subprocess.DEVNULL)
                shared = any(lib in needs for lib in ("libstdc++", "libc++", "libgcc_s"))
                if shared == static or "libc.so" not in needs or (ran.returncode, ran.stdout, ran.stderr) != (0, want, ""):
                    print(f"FAIL static-cxx, {cc}, {how}: needs\n{needs}exit {ran.returncode}, {ran.stdout!r}, {ran.stderr!r}")
                    failed += 1
    return failed


REGISTRY = """
#include <cstdio>
// a registry that code finds by its section's bounds alone
__attribute__((section("numbers"), used)) static int one = 40;
__attribute__((section("numbers"), used)) static int two = 2;
extern int __start_numbers[], __stop_numbers[];
__attribute__((constructor)) static void sum() {
    int n = 0;
    for (int* p = __start_numbers; p != __stop_numbers; ++p) n += *p;
    std::printf("registry %d\\n", n);
    std::fflush(stdout);
}
"""


def long_link(snakehead: Path) -> int:
    """A link whose arguments are given in a file (on Windows, where they are too many for a command): a directory with a space in it"""
    with tempfile.TemporaryDirectory() as tmp:
        t = Path(tmp)
        (t / "app.py").write_text('print("linked")\n', encoding="utf-8")
        r = subprocess.run([str(snakehead), "build", "app.py", "--build-dir", str(t / "the out")], capture_output=True, text=True, cwd=t,
                           stdin=subprocess.DEVNULL, env={**os.environ, "SNAKEHEAD_RESPONSE_FILES": "1"})
        ran = subprocess.run([str(t / r.stdout.split("\n")[-2])], capture_output=True, text=True).stdout if r.returncode == 0 else r.stderr
        if ran != "linked\n":
            print(f"FAIL a link with its arguments in a file: {ran}")
            return 1
    return 0


def no_debug_link(snakehead: Path) -> int:
    """A release with debug = "none" leaves the symbol table and what nothing refers to out of the program
    (Linux): not a library's registry, and the program's reports are the same."""
    if not sys.platform.startswith("linux"):
        return 0
    failed = 0
    with tempfile.TemporaryDirectory() as tmp:
        t = Path(tmp)
        (t / "app.py").write_text("def f(n: int) -> int:\n    return 1 // n\n\nprint(f(1))\nf(0)\n", encoding="utf-8")
        (t / "registry.cpp").write_text(REGISTRY, encoding="utf-8")
        (t / "snakehead.toml").write_text('[host]\nlibraries = ["registry.o"]\n', encoding="utf-8")
        for cc, driver in (("clang", "clang++"), ("gcc", "g++")):
            if not shutil.which(driver):
                continue
            subprocess.run([driver, "-c", "registry.cpp", "-o", "registry.o"], cwd=t, check=True)
            for debug in (True, False):
                r = subprocess.run([str(snakehead), "build", "app.py", "--cc", cc, "--release", "--build-dir", str(t / "out"), *([] if debug else ['--config=profile.release.debug="none"'])],
                                   capture_output=True, text=True, cwd=t, stdin=subprocess.DEVNULL)
                if r.returncode != 0:
                    print(f"FAIL no-debug link, {cc}, debug {debug}: {r.stderr}")
                    failed += 1
                    continue
                exe = t / r.stdout.split("\n")[-2]
                symbols = b".symtab" in exe.read_bytes()
                ran = subprocess.run([str(exe)], capture_output=True, text=True, stdin=subprocess.DEVNULL)
                error = ran.stderr.strip().split("\n")[-1]
                if symbols != debug or (ran.returncode, ran.stdout, error) != (1, "registry 42\n1\n", "ZeroDivisionError: division by zero"):
                    print(f"FAIL no-debug link, {cc}, debug {debug}: a symbol table {symbols}, exit {ran.returncode}, {ran.stdout!r}, {ran.stderr!r}")
                    failed += 1
    return failed


# The error is in a method that is expanded in step(), and step() in main()
FATAL = """import sys


class Node:
    def __init__(self, weight: int) -> None:
        self.weight = weight

    def grow(self, sizes: list[int]) -> int:
        block = [self.weight] * sizes[0]
        return len(block)


def step(n: int, sizes: list[int]) -> int:
    node = Node(n)
    total = 0
    for _ in range(2):
        total += node.grow(sizes)
    return total


def main() -> None:
    print(step(3, [len(sys.argv) * 10 ** 12]))


main()
"""


def release_debug_lines(snakehead: Path) -> int:
    """The debug information of a release build, -g1 on Linux, gives a fatal error the lines and the expanded
    calls that -g gives; -g in SNAKEHEAD_CLANG_FLAGS asks for all of it, the types too."""
    if not sys.platform.startswith("linux"):
        return 0
    failed = 0
    with tempfile.TemporaryDirectory() as tmp:
        t = Path(tmp)
        (t / "app.py").write_text(FATAL, encoding="utf-8")
        for cc, driver in (("clang", "clang++"), ("gcc", "g++")):
            if not shutil.which(driver):
                continue
            sizes = []
            for flags in ("", "-g"):
                r = subprocess.run([str(snakehead), "build", "app.py", "--cc", cc, "--release", "-o", str(t / f"out{flags}")],
                                   capture_output=True, text=True, cwd=t, stdin=subprocess.DEVNULL, env={**os.environ, "SNAKEHEAD_CLANG_FLAGS": flags})
                if r.returncode != 0:
                    print(f"FAIL release debug information, {cc} {flags}: {r.stderr}")
                    failed += 1
                    continue
                exe = t / r.stdout.split("\n")[-2]
                sizes.append(exe.stat().st_size)
                ran = subprocess.run([str(exe)], capture_output=True, text=True, stdin=subprocess.DEVNULL)
                lines = re.findall(r"line (\d+), in (\S+)", ran.stderr)
                if ran.returncode != 1 or not ran.stderr.startswith("Fatal error: memory exhaustion") \
                        or lines != [("25", "<module>"), ("22", "main"), ("17", "step"), ("9", "grow")]:
                    print(f"FAIL release debug information, {cc} {flags}: exit {ran.returncode}, {ran.stderr!r}")
                    failed += 1
            if len(sizes) == 2 and not sizes[0] * 2 < sizes[1]:
                print(f"FAIL release debug information, {cc}: {sizes[0]} bytes, and {sizes[1]} with -g")
                failed += 1
    return failed


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    args = ap.parse_args()
    failed = 0
    for argv, expected in CASES:
        r = subprocess.run([str(args.snakehead), *argv], capture_output=True, text=True, cwd=ROOT,
                           stdin=subprocess.DEVNULL)
        if r.returncode == 0 or r.stderr.strip() != expected:
            print(f"FAIL snakehead {' '.join(argv)}: expected {expected!r}\n  got: {r.stderr.strip()!r}")
            failed += 1
    print(f"{len(CASES) - failed} of {len(CASES)} command-line errors as expected")
    failed += words(args.snakehead)
    failed += version(args.snakehead)
    failed += quiet_build(args.snakehead)
    failed += other_source_map(args.snakehead)
    failed += ast_compare_paths(args.snakehead)
    failed += object_collisions(args.snakehead)
    failed += invalid_utf8_source(args.snakehead)
    failed += mode_option(args.snakehead)
    failed += metadata(args.snakehead)
    failed += interrupted_at_exit(args.snakehead)
    failed += interrupted_sleep(args.snakehead)
    failed += static_cxx(args.snakehead)
    failed += no_debug_link(args.snakehead) + long_link(args.snakehead)
    failed += release_debug_lines(args.snakehead)
    failed += small(args.snakehead)
    failed += cpu(args.snakehead) + fma(args.snakehead)
    failed += pgo(args.snakehead)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
