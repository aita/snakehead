# SPDX-License-Identifier: MIT
"""The programs the documentation shows do what it says. By default each runs under CPython and on the
register VM; --build compiles it too.

A program is docs/examples/NAME.py, or a directory docs/examples/NAME/ whose first module is
main.py. (CPython runs a directory's *_build.py first, cffi's; without cffi it does not run that
program.) What it does is written beside it:

    NAME.out            what it prints, under CPython, on the register VM and compiled
    NAME.args           its arguments, one a line
    NAME.trace          its stderr when an exception that nothing catches ends it (status 1)
    NAME.err            what `snakehead check` says of a program that is refused (it is not run)
    NAME.warn           the warnings `snakehead check` gives of one that is accepted
    NAME.inferred.txt   what `snakehead check --show-inferred` prints
    NAME.options.txt    what `snakehead check --show-options` prints
    NAME.annotate.txt   what `snakehead annotate --diff` prints

In a page, a line `<!-- from: examples/FILE -->` before a fenced block says that the block is that
file. The test fails where the two differ.

    python tests/docs_examples_test.py [--snakehead PATH] [--build] [--release] [--update] [NAME ...]

--release is --build in the release profile. --update writes the expected files from what Snakehead does now (CPython is still compared).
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
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from reports import normalize

ROOT = Path(__file__).resolve().parent.parent
DOCS = ROOT / "docs"
EXAMPLES = DOCS / "examples"
MAIN = ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"

# programs that the register VM does not run, and why
NOT_ON_VM: dict[str, str] = {"ffi": "it calls C functions", "pool": "the VM has one thread"}
# programs that run on these systems only (sys.platform)
ONLY_ON: dict[str, str] = {"ffi": "linux"}   # (its project file names libm.so.6)

# what `check` or `annotate` prints, by the expected file's suffix
COMMANDS = {
    ".inferred.txt": ["check", "--show-inferred"],
    ".options.txt": ["check", "--show-options"],
    ".annotate.txt": ["annotate", "--diff"],
}

SHOWN = re.compile(r"^<!-- from: (\S+) -->\n(```+)[^\n]*\n(.*?)^\2[ \t]*$", re.M | re.S)


def pages() -> list[str]:
    """The faults of the blocks that pages say are files."""
    bad: list[str] = []
    for page in sorted(DOCS.rglob("*.md")):
        text = page.read_text(encoding="utf-8")
        found = SHOWN.findall(text)
        where = page.relative_to(ROOT).as_posix()
        if len(found) != len(re.findall(r"^<!-- from:", text, re.M)):
            bad.append(f"{where}: a `from:` line with no fenced block after it")
        for name, _, block in found:
            path = page.parent / name
            if not path.is_file():
                bad.append(f"{where}: {name}: no such file")
            elif path.read_text(encoding="utf-8").rstrip("\n") != block.rstrip("\n"):
                bad.append(f"{where}: the block shown as {name} is not that file")
    return bad


def programs(names: list[str]) -> list[str]:
    found = [p.stem for p in EXAMPLES.glob("*.py")]
    found += [p.parent.name for p in EXAMPLES.glob("*/main.py")]
    found = [n for n in found if sys.platform.startswith(ONLY_ON.get(n, ""))]
    return sorted(n for n in found if not names or n in names)


def run(argv: list[str], cwd: Path) -> subprocess.CompletedProcess[str]:
    env = {**os.environ, "PYTHONDONTWRITEBYTECODE": "1"}
    return subprocess.run(argv, cwd=cwd, env=env, capture_output=True, text=True, timeout=1800)


class Program:
    def __init__(self, name: str, work: Path, snakehead: str, compiled: bool, release: bool, update: bool) -> None:
        self.name = name
        self.snakehead = snakehead
        self.compiled = compiled
        self.release = release
        self.update = update
        package = (EXAMPLES / name).is_dir()
        self.cwd = work / name if package else work
        self.file = "main.py" if package else f"{name}.py"
        self.build = work / f"{name}.build"
        self.bad: list[str] = []
        args = EXAMPLES / f"{name}.args"
        self.args = args.read_text(encoding="utf-8").split("\n")[:-1] if args.exists() else []

    def expect(self, suffix: str, got: str, what: str) -> None:
        path = EXAMPLES / f"{self.name}{suffix}"
        if self.update:
            path.write_text(got, encoding="utf-8")
        elif path.read_text(encoding="utf-8") != got:
            self.bad.append(f"{what}:\n{got}")

    def has(self, suffix: str) -> bool:
        return (EXAMPLES / f"{self.name}{suffix}").exists()

    def ran(self, p: subprocess.CompletedProcess[str], how: str) -> None:
        """A run's status, stdout and, where the program ends by an exception, stderr."""
        trace = EXAMPLES / f"{self.name}.trace"
        status = 1 if trace.exists() else 0
        if p.returncode != status:
            self.bad.append(f"{how}: status {p.returncode}, not {status}\n{p.stderr}")
            return
        out = EXAMPLES / f"{self.name}.out"
        if p.stdout != out.read_text(encoding="utf-8"):
            self.bad.append(f"{how}: prints\n{p.stdout}")
        if status:
            want = normalize(trace.read_text(encoding="utf-8"), self.cwd, cpython=False)
            got = normalize(p.stderr, self.cwd, cpython=how == "CPython")
            if want != got:
                self.bad.append(f"{how}: reports\n{p.stderr}")

    def test(self) -> list[str]:
        sh = self.snakehead
        for suffix, command in COMMANDS.items():
            if self.has(suffix):
                p = run([sh, *command, self.file], self.cwd)
                self.expect(suffix, p.stdout, " ".join(command))
        if self.has(".err"):
            p = run([sh, "check", self.file], self.cwd)
            if p.returncode == 0:
                self.bad.append("check accepts it")
            else:
                self.expect(".err", p.stderr, "check says")
            return self.bad
        if not self.has(".out"):
            if not any(self.has(s) for s in (*COMMANDS, ".warn")):
                self.bad.append("no expected file")
                return self.bad
        if self.has(".warn"):
            p = run([sh, "check", self.file], self.cwd)
            self.expect(".warn", p.stderr, "check warns")
        if not self.has(".out"):
            return self.bad
        builds = sorted(self.cwd.glob("*_build.py")) if (EXAMPLES / self.name).is_dir() else []
        # (the examples use the syntax of 3.12)
        if sys.version_info >= (3, 12) and (not builds or importlib.util.find_spec("cffi")):
            for build in builds:
                p = run([sys.executable, build.name], self.cwd)
                if p.returncode:
                    self.bad.append(f"{build.name}: status {p.returncode}\n{p.stderr}")
            if self.update:
                p = run([sys.executable, self.file, *self.args], self.cwd)
                (EXAMPLES / f"{self.name}.out").write_text(p.stdout, encoding="utf-8")
            self.ran(run([sys.executable, self.file, *self.args], self.cwd), "CPython")
        if self.name not in NOT_ON_VM:
            self.ran(run([sh, "vm", "--run", self.file, "-o", f"{self.build}.shbc", *self.vm_args()], self.cwd), "vm --run")
        if not self.compiled:
            return self.bad
        options = ["--release"] if self.release else []
        p = run([sh, "build", self.file, "-o", str(self.build), *options], self.cwd)
        if p.returncode:
            self.bad.append(f"build: status {p.returncode}\n{p.stderr}")
            return self.bad
        exe = p.stdout.split("\n")[-2]
        self.ran(run([str(self.cwd / exe), *self.args], self.cwd), "compiled")
        return self.bad

    def vm_args(self) -> list[str]:
        return ["--", *self.args] if self.args else []


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--snakehead", default=str(MAIN))
    ap.add_argument("--build", action="store_true")
    ap.add_argument("--release", action="store_true")
    ap.add_argument("--update", action="store_true")
    ap.add_argument("-j", type=int, default=os.cpu_count() or 1)
    ap.add_argument("names", nargs="*")
    args = ap.parse_args()
    snakehead = str(Path(args.snakehead).resolve())
    bad: list[str] = [] if args.update else pages()
    names = programs(args.names)
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp) / "examples"
        shutil.copytree(EXAMPLES, work)
        all_ = [Program(n, work, snakehead, args.build or args.release, args.release, args.update) for n in names]
        # the first of them alone: it builds the VM
        results = [all_[0].test()] if all_ else []
        with ThreadPoolExecutor(args.j) as pool:
            results += pool.map(Program.test, all_[1:])
    bad += [f"{p.name}: {b}" for p, found in zip(all_, results) for b in found]
    for b in bad:
        print(f"FAIL {b}")
    print(f"{len(names)} programs, {len(bad)} faults")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
