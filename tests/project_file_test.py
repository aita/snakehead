# SPDX-License-Identifier: MIT
"""The project file: snakehead.toml, and [tool.snakehead] of a pyproject.toml (docs/options.md, "The project file").

    python tests/project_file_test.py [--snakehead EXE]

- what each table and key says, by `check --report=options` or by what the program does;
- which file is read: the nearest directory's, snakehead.toml before a pyproject.toml beside it;
- [bin.NAME]: by --bin, and by the program's path; its keys over [build]'s, and the command line's and the comment's over both;
- [[overrides]]: which modules a pattern names, the last that names one, what a module's own comment says over it;
- [profile.NAME]: what one inherits, and that a build has it;
- --config: over the file, the comment and [bin.NAME], and under an option of the command line;
- the errors, each with its place in the file.

How TOML itself is read: tests/toml_test.py.
"""
from __future__ import annotations

import argparse
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

APP = "import legacy.old\nimport tidy\n\n\ndef main() -> None:\n    print(legacy.old.f(3), tidy.g(4))\n\n\nif __name__ == \"__main__\":\n    main()\n"
FILES = {
    "app.py": APP, "legacy/__init__.py": "", "legacy/old.py": "def f(x: int) -> int:\n    return x + 1\n", "tidy.py": "def g(x: int) -> int:\n    return x + 2\n",
}
LOOSE = "def f(x: int) -> int:\n    y = x\n    y = str(y)\n    return x + len(y)\n"   # (a variable of two types, which typed code has not)

# (what, the files over FILES, the command, whether it succeeds, what it says)
CASES: list[tuple[str, dict[str, str | None], list[str], bool, str]] = [
    ("an empty file", {"snakehead.toml": ""}, ["check", "--report=options", "app.py"], True, "\0app.py: ok"),
    ("[build]", {"snakehead.toml": '[build]\ngc = "mini"\nhash-seed = 7\nstatic-cxx = true\nopt = false\n'}, ["check", "--report=options", "app.py"], True,
     "\0gc=mini                      snakehead.toml\nhash-seed=7                  snakehead.toml\nstatic-cxx                   snakehead.toml\n"),
    ("profile", {"snakehead.toml": '[build]\nprofile = "release"\n[profile.release]\nopt-level = "s"\ncpu = "x86-64-v2"\nseparate-methods = true\n'}, ["check", "--report=options", "app.py"], True,
     "\0profile=release              snakehead.toml\nopt-level=s                  the profile release\ncpu=x86-64-v2                the profile release\nseparate-methods             the profile release\n"),
    ("opt-level 3", {"snakehead.toml": "[profile.release]\nopt-level = 3\n"}, ["check", "--report=options", "app.py"], True, "\0app.py: ok"),
    ("a profile that is not this build's", {"snakehead.toml": '[profile.release]\nopt-level = "s"\n'}, ["check", "--report=options", "app.py"], True, "\0app.py: ok"),
    ("--profile", {"snakehead.toml": '[build]\nprofile = "release"\n[profile.tiny]\ninherits = "small"\ndebug = "none"\n[profile.small]\ninherits = "release"\nopt-level = "s"\n'},
     ["check", "--report=options", "--profile", "tiny", "app.py"], False, "--profile is no option of check"),
    ("a profile of a profile", {"snakehead.toml": '[build]\nprofile = "tiny"\n[profile.tiny]\ninherits = "small"\ndebug = "none"\n[profile.small]\ninherits = "release"\nopt-level = "s"\ndebug-checks = true\n'},
     ["check", "--report=options", "app.py"], True, "\0profile=tiny                 snakehead.toml\nopt-level=s                  the profile tiny\ndebug=none                   the profile tiny\ndebug-checks                 the profile tiny\n"),
    ("one that inherits itself", {"snakehead.toml": '[build]\nprofile = "a"\n[profile.a]\ninherits = "b"\n[profile.b]\ninherits = "a"\n'}, ["check", "app.py"], False, "[profile.a] inherits itself: a, b, a"),
    ("one that is not there", {"snakehead.toml": '[build]\nprofile = "fast"\n'}, ["check", "app.py"], False, "there is no profile fast: there is dev, release, test; write [profile.fast] for another"),
    ("... nearly", {"snakehead.toml": '[build]\nprofile = "relase"\n'}, ["check", "app.py"], False, "there is no profile relase: did you mean release?"),
    ("cpu of one that does not optimise", {"snakehead.toml": '[profile.dev]\ncpu = "native"\n'}, ["check", "app.py"], False, "the profile dev has cpu, which is of an optimised build, and its opt-level is 0"),
    # --config
    ("--config", {"snakehead.toml": '[build]\nint = 32\ngc = "mini"\n'}, ["check", "--report=options", "--config", "build.int=64", "app.py"], True, "\0int=64                       --config\ngc=mini                      snakehead.toml\n"),
    ("--config without a file", {}, ["check", "--report=options", "--config=build.gc=\"mini\"", "app.py"], True, "\0gc=mini                      --config\n"),
    ("--config over [bin]", {"snakehead.toml": '[bin.app]\npath = "app.py"\nint = 32\n'}, ["check", "--report=options", "--config", "build.int=64", "app.py"], True, "\0int=64                       --config\n"),
    ("--config over the comment", {"app.py": "# snakehead: int=32\n" + APP}, ["check", "--report=options", "--config", "build.int=64", "app.py"], True, "\0int=64                       --config\n"),
    ("an option over --config", {}, ["check", "--report=options", "--int=32", "--config", "build.int=64", "app.py"], True, "\0int=32                       the command line\n"),
    ("--config of a profile", {"snakehead.toml": '[build]\nprofile = "release"\n[profile.release]\ncpu = "x86-64-v2"\n'}, ["check", "--report=options", "--config", 'profile.release.opt-level="s"', "app.py"], True,
     "\0profile=release              snakehead.toml\nopt-level=s                  the profile release\ncpu=x86-64-v2                the profile release\n"),
    ("--config of a warning, over a module's comment", {"tidy.py": "# snakehead: cpython-diff-warnings=off\ndef g(x: int) -> int:\n    y: float = 2\n    print(y)\n    return x\n"},
     ["check", "--config", 'lints.cpython-diff="error"', "app.py"], False, "tidy.py:3:16: error: differs from CPython"),
    ("--config twice", {}, ["check", "--report=options", "--config", "build.int=64", "--config", 'build.gc="mini"', "app.py"], True, "\0int=64                       --config\ngc=mini                      --config\n"),
    ("--config of a bare word", {}, ["check", "--config", "build.gc=mini", "app.py"], False, '--config build.gc=mini: mini is no value: a string is in quotes, as in "mini"'),
    ("--config of no key", {}, ["check", "--config", "build.gcc=1", "app.py"], False, "--config build.gcc=1: there is no gcc in [build]: did you mean gc?"),
    ("--config of a program", {}, ["check", "--config", 'bin.a.path="a.py"', "app.py"], False, "there is no bin in the project file"),
    ("dotted keys", {"snakehead.toml": 'build.gc = "mini"\nlints.always-raises = "error"\n'}, ["check", "--report=options", "app.py"], True,
     "\0gc=mini                      snakehead.toml\nalways-raises-warnings=error snakehead.toml\n"),
    ("[exports]", {"snakehead.toml": '[exports]\nmodules = ["nope"]\n'}, ["check", "app.py"], False, "modules in [exports] of snakehead.toml names nope, which is no module of the program"),
    # which file
    ("pyproject.toml", {"pyproject.toml": '[project]\nname = "x"\n\n[tool.snakehead.build]\ngc = "mini"\n'}, ["check", "--report=options", "app.py"], True, "\0gc=mini                      pyproject.toml\n"),
    ("a pyproject.toml of others", {"pyproject.toml": "[tool.ruff]\nline-length = 88\n"}, ["check", "--report=options", "app.py"], True, "\0app.py: ok"),
    ("one that is wrong, of others", {"pyproject.toml": "[tool.ruff\n"}, ["check", "app.py"], True, "app.py: ok"),
    ("both", {"snakehead.toml": '[build]\ngc = "mini"\n', "pyproject.toml": '[tool.snakehead.build]\ngc = "incremental"\n'}, ["check", "--report=options", "app.py"], True,
     "pyproject.toml: warning: [tool.snakehead] is not read: snakehead.toml is beside it\ngc=mini                      snakehead.toml\n"),
    ("the nearest", {"snakehead.toml": '[build]\ngc = "mini"\n', "in/pyproject.toml": '[tool.snakehead.build]\ngc = "incremental"\n', "in/a.py": "print(1)\n"}, ["check", "--report=options", "in/a.py"], True,
     "\0gc=incremental               pyproject.toml\n"),
    ("above one of others", {"snakehead.toml": '[build]\ngc = "mini"\n', "in/pyproject.toml": "[tool.ruff]\n", "in/a.py": "print(1)\n"}, ["check", "--report=options", "in/a.py"], True, "\0gc=mini                      snakehead.toml\n"),
    ("--project", {"snakehead.toml": '[build]\ngc = "mini"\n', "other.toml": '[build]\ngc = "incremental"\n'}, ["check", "--report=options", "--project", "other.toml", "app.py"], True,
     "\0gc=incremental               other.toml\n"),
    ("--project of a pyproject.toml without the table", {"pyproject.toml": "[project]\n"}, ["check", "--project", "pyproject.toml", "app.py"], False, "pyproject.toml has no [tool.snakehead]"),
    ("the old file", {"snakehead.build": "build()\n"}, ["check", "app.py"], False, "snakehead.build is no project file any more: write it as snakehead.toml"),
    # [bin.NAME]
    ("--bin", {"snakehead.toml": '[build]\ngc = "mini"\nint = "big"\n[bin.app]\npath = "app.py"\nint = 64\n'}, ["check", "--report=options", "--bin", "app"], True,
     "\0gc=mini                      snakehead.toml\nint=64                       snakehead.toml\napp.py: ok"),
    ("a program by its path", {"snakehead.toml": '[bin.app]\npath = "./app.py"\nint = 64\n[bin.tidy]\npath = "tidy.py"\n'}, ["check", "--report=options", "app.py"], True, "\0int=64                       snakehead.toml\n"),
    ("another program", {"snakehead.toml": '[bin.app]\npath = "app.py"\nint = 64\n'}, ["check", "--report=options", "tidy.py"], True, "\0tidy.py: ok"),
    ("the command line over [bin]", {"snakehead.toml": '[bin.app]\npath = "app.py"\nint = 64\n'}, ["check", "--report=options", "--bin", "app", "--int=32"], True, "\0int=32                       the command line\n"),
    ("the comment over [bin]", {"app.py": "# snakehead: int=32\n" + APP, "snakehead.toml": '[bin.app]\npath = "app.py"\nint = 64\n'}, ["check", "--report=options", "--bin", "app"], True, "\0int=32                       app.py:1\n"),
    ("run --bin", {"snakehead.toml": '[bin.app]\npath = "app.py"\n'}, ["run", "--bin", "app"], True, "4 6\n"),
    ("--bin of none", {"snakehead.toml": '[bin.app]\npath = "app.py"\n'}, ["check", "--bin", "ap"], False, "snakehead.toml has [bin.app]"),
    ("--bin where no program is named", {"snakehead.toml": "[build]\n"}, ["check", "--bin", "app"], False, 'names no program: write [bin.app] with path = "FILE.py"'),
    ("--bin and FILE", {"snakehead.toml": '[bin.app]\npath = "app.py"\n'}, ["check", "app.py", "--bin", "app"], False, "app.py and --bin app: one or the other says the program"),
    ("one path of two programs", {"snakehead.toml": '[bin.a]\npath = "app.py"\n[bin.b]\npath = "app.py"\n'}, ["check", "app.py"], False, "[bin.a] and [bin.b] both have the path app.py: say which with --bin"),
    ("... said", {"snakehead.toml": '[bin.a]\npath = "app.py"\n[bin.b]\npath = "app.py"\nint = 64\n'}, ["check", "--report=options", "--bin", "b"], True, "\0int=64"),
    # [[overrides]]
    ("no hints, no override", {"legacy/old.py": LOOSE}, ["check", "app.py"], False, "legacy/old.py:3:"),
    ("a pattern", {"legacy/old.py": LOOSE, "snakehead.toml": '[[overrides]]\nmodule = "legacy.*"\nmode = "python"\n'}, ["check", "--report=options", "app.py"], True, "\0mode=python                  snakehead.toml, for legacy.*\n"),
    ("a module's name", {"legacy/old.py": LOOSE, "snakehead.toml": '[[overrides]]\nmodule = ["legacy.old", "legacy"]\nmode = "python"\n'}, ["check", "app.py"], True, "app.py: ok"),
    ("a package without its modules", {"legacy/old.py": LOOSE, "snakehead.toml": '[[overrides]]\nmodule = "legacy"\nmode = "python"\n'}, ["check", "app.py"], False, "legacy/old.py:3:"),
    ("the last that names it", {"legacy/old.py": LOOSE, "snakehead.toml": '[[overrides]]\nmodule = "legacy.*"\nmode = "python"\n[[overrides]]\nmodule = "legacy.old"\nmode = "snakehead"\n'}, ["check", "app.py"], False, "legacy/old.py:3:"),
    ("all but some", {"legacy/old.py": LOOSE, "snakehead.toml": '[build]\nmode = "python"\n[[overrides]]\nmodule = "legacy.*"\nmode = "snakehead"\n'}, ["check", "app.py"], False, "legacy/old.py:3:"),
    ("the file before an override", {"legacy/old.py": "# snakehead: mode=snakehead\n" + LOOSE, "snakehead.toml": '[[overrides]]\nmodule = "legacy.*"\nmode = "python"\n'}, ["check", "app.py"], False, "legacy/old.py:4:"),
    ("an override before the command line", {"legacy/old.py": LOOSE, "snakehead.toml": '[[overrides]]\nmodule = "legacy.*"\nmode = "snakehead"\n'}, ["check", "--mode=python", "app.py"], False, "legacy/old.py:3:"),
    ("[build] before the command line", {"legacy/old.py": LOOSE, "snakehead.toml": '[build]\nmode = "snakehead"\n'}, ["check", "--mode=python", "app.py"], False, "legacy/old.py:3:"),
    ("--config for [build]", {"legacy/old.py": LOOSE, "snakehead.toml": '[build]\nmode = "snakehead"\n'}, ["check", "--config", 'build.mode="python"', "app.py"], True, "app.py: ok"),
    ("the file before --config", {"legacy/old.py": "# snakehead: mode=snakehead\n" + LOOSE}, ["check", "--config", 'build.mode="python"', "app.py"], False, "legacy/old.py:4:"),
    ("the command line for what says nothing", {"legacy/old.py": LOOSE}, ["check", "--mode=python", "app.py"], True, "app.py: ok"),
    ("an installed package is python by itself", {"site-packages/legacy/old.py": "import os  # type: ignore\n" + LOOSE, "legacy/__init__.py": None, "legacy/old.py": None, "snakehead.toml": '[build]\npaths = ["site-packages"]\nmode = "snakehead"\n'}, ["check", "app.py"], True, "app.py: ok"),
    ("... but for an override", {"site-packages/legacy/old.py": LOOSE, "legacy/__init__.py": None, "legacy/old.py": None, "snakehead.toml": '[build]\npaths = ["site-packages"]\n[[overrides]]\nmodule = "legacy.*"\nmode = "snakehead"\n'}, ["check", "app.py"], False, "old.py:3:"),
    ("over a program's own keys", {"legacy/old.py": LOOSE, "snakehead.toml": '[bin.app]\npath = "app.py"\nmode = "snakehead"\n[[overrides]]\nmodule = "legacy.*"\nmode = "python"\n'}, ["check", "app.py"], True, "app.py: ok"),
    ("a warning of one module", {"legacy/old.py": "def f(x: int) -> int:\n    y: float = 2\n    print(y)\n    return x\n", "tidy.py": "def g(x: int) -> int:\n    y: float = 2\n    print(y)\n    return x\n",
                                 "snakehead.toml": '[[overrides]]\nmodule = "legacy.*"\nlints = { cpython-diff = "off" }\n'}, ["check", "app.py"], True, "\0./tidy.py:2:16: warning: differs from CPython"),
    ("... an error in one", {"legacy/old.py": "def f(x: int) -> int:\n    y: float = 2\n    print(y)\n    return x\n",
                             "snakehead.toml": '[lints]\ncpython-diff = "off"\n[[overrides]]\nmodule = "legacy.*"\nlints.cpython-diff = "error"\n'}, ["check", "app.py"], False, "legacy/old.py:2:16: error: differs from CPython"),
    ("... its comment over it", {"legacy/old.py": "# snakehead: cpython-diff-warnings=off\ndef f(x: int) -> int:\n    y: float = 2\n    print(y)\n    return x\n",
                                 "snakehead.toml": '[[overrides]]\nmodule = "legacy.*"\nlints.cpython-diff = "error"\n'}, ["check", "app.py"], True, "\0app.py: ok"),
    ("... the command line over both", {"legacy/old.py": "def f(x: int) -> int:\n    y: float = 2\n    print(y)\n    return x\n",
                                        "snakehead.toml": '[[overrides]]\nmodule = "legacy.*"\nlints.cpython-diff = "error"\n'}, ["check", "--cpython-diff-warnings=off", "app.py"], True, "\0app.py: ok"),
]

# A project file, and what is said of it (from its start, but for the file's name)
WRONG = [
    ("[build\n", "1:7: error: expected ] after build, not the end of the line"),
    ("[biuld]\n", "1:2: error: there is no biuld in the project file: did you mean build?"),
    ("gc = 1\n", "1:1: error: there is no gc in the project file"),
    ("[build]\nhash_seed = 1\n", "2:1: error: there is no hash_seed in [build]: did you mean hash-seed?"),
    ("[build]\nkind = 1\n", "2:1: error: there is no kind in [build]: it has vm, standalone, target"),
    ('[build]\ngc = "x"\n', '2:6: error: gc in [build] takes "mini", "incremental" or "default", not "x"'),
    ("[build]\ngc = 1\n", "2:6: error: gc in [build] takes a string, not a whole number"),
    ('[build]\nvm = "yes"\n', "2:6: error: vm in [build] takes true or false, not a string"),
    ('[build]\nint = 63\n', '2:7: error: int in [build] takes "big", "native", 64 or 32'),
    ("[build]\npaths = [1]\n", "2:10: error: paths in [build] takes an array of strings, and a whole number is in it"),
    ("[build]\nstandalone = true\n", " error: standalone goes with vm = true"),
    ('[build]\nvm = true\ntarget = "wasm"\n', " error: vm and target: a program is an image for the VM"),
    ('[build]\nmode = "dynamic"\n', '2:8: error: mode in [build] takes "snakehead" or "python", not "dynamic"'),
    ('[build]\nmode = "system"\n', "2:8: error: mode=system is not in this version yet: a module is written in snakehead or python"),
    ("[build]\ndynamic = true\n", "2:1: error: there is no dynamic in [build]"),
    ("build = 1\n", "1:9: error: build takes a table, not a whole number"),
    ('[profile.dev]\ninherits = "release"\n', "1:10: error: [profile.dev] inherits nothing: it is what others inherit"),
    ("[profile.fast]\ncpu = 'native'\n", "1:10: error: [profile.fast] needs inherits, the profile that it is like"),
    ("[profile.release]\nopt-level = 2\n", '2:13: error: opt-level in [profile.release] takes 0 (quick to compile), 3 (for speed) or "s" (for size)'),
    ("[lints]\nuntypd = 'off'\n", "2:1: error: there is no untypd in [lints]: did you mean untyped?"),
    ("[host]\nmain = 'a.cpp'\nrunner = 'f'\n", " error: [host] takes runner or main, not both"),
    ("[host]\ndefines = ['A', '1B']\n", '2:17: error: defines in [host] takes NAME or NAME=VALUE, not "1B"'),
    ("[ffi.libraries]\na = 1\n", "2:5: error: a in [ffi.libraries] takes a library (a path or a name), or a table"),
    ("[ffi.libraries.a]\nwindow = 'x'\n", "2:1: error: there is no window in [ffi.libraries.a]: did you mean windows?"),
    ("[vm]\ndispatch = 'x'\n", '2:12: error: dispatch in [vm] takes "goto" or "switch", not "x"'),
    ("[application]\nidentifier = 'x'\n", "2:14: error: identifier in [application] must be names with dots between"),
    ("[bin.a]\nint = 64\n", "1:6: error: [bin.a] needs path, the program's file"),
    ("[bin.a]\npath = 'a.py'\ngc = 'x'\n", '3:6: error: gc in [bin.a] takes "mini"'),
    ("[bin.a]\npath = 'a.py'\nmain = 'x'\n", "3:1: error: there is no main in [bin.a]"),
    ("[overrides]\nmodule = 'a'\n", "1:1: error: overrides is written [[overrides]], once for each group of modules"),
    ("[[overrides]]\nmodule = 'a*'\n", "2:10: error: module in [[overrides]] takes a module's name (a.b), or with .* after it"),
    ("[[overrides]]\nmodule = 'a'\ngc = 'mini'\n", "3:1: error: there is no gc in [[overrides]]: it has module, mode, lints"),
    ('[[overrides]]\nmode = "python"\n', "1:1: error: [[overrides]] needs module, the names of modules"),
]


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    exe = str(ap.parse_args().snakehead.resolve())
    wrong = [(f"wrong: {text!r}", {"snakehead.toml": text}, ["check", "app.py"], False, "\0snakehead.toml:" + says) for text, says in WRONG]
    version = '[project]\nversion = "1.2"\n[tool.snakehead.application]\nversion = "3"\n'
    wrong.append(("a version twice", {"pyproject.toml": version}, ["check", "app.py"], False, "\0pyproject.toml:4:11: error: version in [application]: the version is in [project] of pyproject.toml already"))

    def one(job: tuple[int, tuple[str, dict[str, str | None], list[str], bool, str]]) -> str | None:
        k, (what, files, command, succeeds, says) = job
        d = Path(tmp) / str(k)
        for name, text in {**FILES, **files}.items():
            if text is None:   # (not there)
                continue
            (d / name).parent.mkdir(parents=True, exist_ok=True)
            (d / name).write_text(text, encoding="utf-8")
        r = subprocess.run([exe, *command], cwd=d, capture_output=True, text=True, encoding="utf-8")
        said = "\0" + (r.stderr + r.stdout).replace("\\", "/").replace(f"{d.as_posix()}/", "")
        if (r.returncode == 0) == succeeds and says in said:
            return None
        return f"FAIL {what}: {' '.join(command)}\n  expected: {'success' if succeeds else 'an error'}, {says!r}\n  got exit {r.returncode}: {said!r}"

    def built(tmp: Path) -> list[str]:
        """The directory of a build says its profile, and the program whether it has the runtime's checks"""
        d = tmp / "built"
        d.mkdir()
        (d / "a.py").write_text("print(1)\n", encoding="utf-8")
        (d / "snakehead.toml").write_text('[profile.release]\nopt-level = "s"\n[profile.quick]\ninherits = "dev"\ndebug-checks = false\n[profile.checked]\ninherits = "release"\nopt-level = 3\ndebug-checks = true\n', encoding="utf-8")
        out: list[str] = []
        plain = 0
        for options, where, checks in (([], "-dev", True), (["--profile", "quick"], "-dev", False), (["--release"], "-release-small", False), (["--release", "--size=normal"], "-release", False),
                                       (["--profile", "checked"], "-release", True), (["--config", "profile.dev.opt-level=3"], "-release", True)):
            r = subprocess.run([exe, "build", "a.py", "--static-cxx", *options], cwd=d, capture_output=True, text=True, encoding="utf-8")
            made = d / r.stdout.strip().splitlines()[-1] if r.returncode == 0 else d
            # (a dev build has a text that only the checks have; a release drops it, and is larger with them)
            data = made.read_bytes() if r.returncode == 0 else b""
            if where == "-release" and not checks:
                plain = len(data)
            has = b"a host function raised while an exception was pending" in data if where == "-dev" else len(data) > plain and where == "-release"
            if not made.parent.name.endswith(where) or has != checks:
                out.append(f"FAIL build {options}: {made}, not in *{where}, or the runtime's checks are {has}, not {checks}\n{r.stderr[-800:]}")
        return out

    with tempfile.TemporaryDirectory() as tmp, ThreadPoolExecutor(4) as pool:
        failed = [f for f in pool.map(one, enumerate(CASES + wrong)) if f] + built(Path(tmp))
    print("\n".join(failed) or f"{len(CASES)} project files as expected, {len(wrong)} refused")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
