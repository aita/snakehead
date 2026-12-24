# SPDX-License-Identifier: MIT
"""snakehead build --kind (docs/design/build-kinds.md): the same programs in each form.

    python tests/build_kinds_test.py [--kind native] [--kind bytecode] [--snakehead EXE] [--shvm EXE]

Each program of PROGRAMS is built in each kind and run with arguments: its stdout, its exit status
and its uncaught exception's report must be CPython's. Then the errors: what a kind cannot take is an
error of the build, at the import that needs more, before any file is written; the option's own
errors; build(kind=...) in snakehead.build; the notices beside each form.

shvm is built first (runtime/vm/build.py, into build/vm-kinds) unless --shvm names one.
"""
from __future__ import annotations

import argparse
import os
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from oracle import require_oracle

ROOT = Path(__file__).resolve().parent.parent
KINDS = ("native", "bytecode")
ON_VM = ("bytecode",)

# (the program, its arguments)
PROGRAMS: list[tuple[str, list[str]]] = [("tests/cases/closures.py", []), ("tests/cases/formatting.py", []), ("tests/cases/notices.py", []),
            ("tests/corpus/paths.py", []), ("tests/modules/zoo/zoo.py", [])]

# sys.argv, the exit status, a report of several frames; in a directory with a space and letters that are not ASCII
OWN = {
    "argv.py": ("import sys\n\nprint(len(sys.argv), sys.argv[1:])\nsys.exit(len(sys.argv))\n",
                ["a b", "", "\xe9t\xe9", "\u65e5\u672c", "--repl", "-c", "*"]),
    "raises.py": ("def inner(n: int) -> int:\n    return 10 // n\n\n\ndef outer(n: int) -> int:\n    return inner(n) + 1\n\n\n"
                  'print("before")\nprint(outer(0))\n', []),
    "message.py": ('import sys\n\nprint("out")\nsys.exit("to stderr")\n', []),
}
ODD_DIRECTORY = "a dir \xe9 \u65e5"

THREADS = "import threading\n\n\ndef work() -> None:\n    print(1)\n\n\nt = threading.Thread(target=work)\nt.start()\nt.join()\n"


def run(cmd: list[str], **more: object) -> subprocess.CompletedProcess[str]:
    return subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8", stdin=subprocess.DEVNULL, timeout=600, **more)  # type: ignore[call-overload,no-any-return]


def last_line(text: str) -> str:
    lines = [x for x in text.splitlines() if x.strip()]
    return lines[-1] if lines else ""


def frames(text: str) -> list[str]:
    """A report's frames: line and function (a native build names the file as it was given)."""
    return [x.split(", ", 1)[1] for x in text.splitlines() if x.startswith('  File "')]


class Test:
    def __init__(self, snakehead: Path, shvm: Path, kinds: list[str]) -> None:
        self.snakehead, self.shvm, self.kinds = snakehead, shvm, kinds
        self.env = dict(os.environ, SNAKEHEAD_SHVM=str(shvm), PYTHONUTF8="1", PYTHONHASHSEED="0")
        self.failures: list[str] = []

    def fail(self, what: str) -> None:
        self.failures.append(what)
        print(f"FAIL {what}", flush=True)

    def build(self, src: Path, out: Path, *options: str) -> subprocess.CompletedProcess[str]:
        return run([str(self.snakehead), "build", src.name, "-o", str(out), *options], cwd=src.parent, env=self.env)

    def program(self, src: Path, args: list[str], out: Path) -> None:
        """src in every kind at once, each run as its user would"""
        name = src.name
        b = self.build(src, out, "--kind=" + ",".join(self.kinds))
        built = b.stdout.splitlines()
        if b.returncode != 0 or len(built) != len(self.kinds):
            self.fail(f"{name}: the build: exit status {b.returncode}, {b.stdout!r}\n{b.stderr[-2000:]}")
            return
        py = run([sys.executable, name, *args], cwd=src.parent, env={**self.env, "PYTHONPATH": str(ROOT / "cpython-compat")})
        for kind, path in zip(self.kinds, built):
            cmd = [str(self.shvm), path] if kind == "bytecode" else [path]
            got = run([*cmd, *args], cwd=src.parent, env=self.env)
            wrong = []
            if got.stdout != py.stdout:
                wrong.append(f"stdout {got.stdout[-500:]!r}, CPython {py.stdout[-500:]!r}")
            if got.returncode != py.returncode:
                wrong.append(f"exit status {got.returncode}, CPython {py.returncode}")
            want = frames(py.stderr)
            # (the VM starts at the function that `if __name__ == "__main__":` calls: no frame of <module>)
            if kind in ON_VM and "__main__" in (src.read_text(encoding="utf-8")) and want and want[0].endswith("in <module>"):
                want = want[1:]
            if last_line(got.stderr) != last_line(py.stderr) or frames(got.stderr) != want:
                wrong.append(f"stderr {got.stderr!r}, CPython {py.stderr!r}")
            if not (Path(path).parent / "THIRD-PARTY-NOTICES.txt").is_file():
                wrong.append("no THIRD-PARTY-NOTICES.txt beside it")
            if wrong:
                self.fail(f"{name} as {kind}: " + "; ".join(wrong))
            else:
                print(f"ok   {name} as {kind}", flush=True)

    def refused(self, what: str, src: Path, options: list[str], error: str) -> None:
        """A build that ends with `error` and leaves no file"""
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp) / "out"
            b = self.build(src, out, *options)
            left = [p for p in out.rglob("*") if p.is_file()] if out.exists() else []
            if b.returncode == 0 or last_line(b.stderr) != error or left:
                self.fail(f"{what}: exit status {b.returncode}, {last_line(b.stderr)!r}, not {error!r}; files left: {left}")
            else:
                print(f"ok   {what}", flush=True)

    def errors(self, tmp: Path) -> None:
        plain, threads = tmp / "plain.py", tmp / "threads.py"
        plain.write_text('print("plain")\n', encoding="utf-8")
        threads.write_text(THREADS, encoding="utf-8")
        self.refused("threading in a list of kinds", threads, ["--kind=native,bytecode"],
                     "threads.py:1:1: error: import of threading: bytecode runs on the register VM, which has one thread, build it with --kind=native")
        self.refused("a host's program", ROOT / "tests/hosts/counter/tally.py", ["--kind=bytecode"],
                     "tally.py:2:1: error: import of counter: bytecode runs on a VM without the program's host, build it with --kind=native")
        self.refused("snakehead.ffi", ROOT / "tests/ffi/args.py", ["--kind=bytecode"],
                     "args.py:7:1: error: import of _tiny: bytecode runs on the register VM, which has no snakehead.ffi, build it with --kind=native")
        self.refused("an unknown kind", plain, ["--kind=exe"],
                     'snakehead: error: --kind takes native, bytecode, bundle, wasm, or several with commas, not "exe"')
        self.refused("--cc wasm with another kind", plain, ["--cc", "wasm", "--kind=native"],
                     "snakehead: error: --cc wasm is --kind=wasm, not --kind=native: --cc names the C++ compiler of a native build")
        self.refused("--release of bytecode", plain, ["--release", "--kind=bytecode"],
                     "snakehead: error: --release is of a program compiled to C++: --kind=bytecode compiles none")
        self.refused("--no-bigint of bytecode", plain, ["--no-bigint", "--kind=bytecode"],
                     "snakehead: error: bytecode runs on the register VM, which has Python's int only: --no-bigint "
                     "(build(bigint=False) in the project file) is of programs compiled to C++")

    def project_file(self, tmp: Path) -> None:
        """build(kind=...), which --kind replaces, and `run` of one kind"""
        src = tmp / "project" / "app.py"
        src.parent.mkdir()
        src.write_text('import sys\n\nprint("app", sys.argv[1:])\n', encoding="utf-8")
        project = src.parent / "snakehead.build"
        for text, options, kinds in (('build(kind="bytecode")\n', [], ["bytecode"]),
                                     ('build(kind=["native", "bytecode"])\n', [], ["native", "bytecode"]),
                                     ('build(kind="native")\n', ["--kind", "bytecode"], ["bytecode"])):
            project.write_text(text, encoding="utf-8")
            b = self.build(src, tmp / "out", *options)
            made = ["bytecode" if p.endswith(".shbc") else "native" for p in b.stdout.splitlines()]
            if b.returncode != 0 or made != kinds:
                self.fail(f"{text.strip()} {options}: exit status {b.returncode}, made {made}, not {kinds}\n{b.stderr[-1000:]}")
            else:
                print(f"ok   {text.strip()} {' '.join(options)}".rstrip(), flush=True)
        project.write_text('build(kind="exe")\n', encoding="utf-8")
        b = self.build(src, tmp / "out")
        if b.returncode == 0 or 'kind= takes "native", "bytecode", "bundle" or "wasm", or a list of them, not "exe"' not in b.stderr:
            self.fail(f'build(kind="exe"): exit status {b.returncode}, {b.stderr!r}')
        project.write_text("", encoding="utf-8")
        r = run([str(self.snakehead), "run", src.name, "-o", str(tmp / "out"), "--kind=bytecode", "--", "x", "y z"], cwd=src.parent, env=self.env)
        if (r.returncode, r.stdout) != (0, "app ['x', 'y z']\n"):
            self.fail(f"run --kind=bytecode: exit status {r.returncode}, {r.stdout!r}\n{r.stderr[-1000:]}")
        else:
            print("ok   run --kind=bytecode", flush=True)


def main() -> int:
    ap = argparse.ArgumentParser(description="snakehead build --kind: the same programs in each form")
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "bin" / "main.exe")
    ap.add_argument("--shvm", type=Path)
    ap.add_argument("--kind", action="append", choices=KINDS, help=f"these kinds only (default: {', '.join(KINDS)})")
    args = ap.parse_args()
    require_oracle("tests/build_kinds_test.py")
    shvm = args.shvm
    if shvm is None:
        # (a directory of its own: the CI runs vm_test.py at the same time)
        r = subprocess.run([sys.executable, str(ROOT / "runtime" / "vm" / "build.py"), "-o", str(ROOT / "build" / "vm-kinds")], capture_output=True, text=True)
        if r.returncode != 0:
            print(r.stdout + r.stderr + "FAIL: shvm does not build")
            return 1
        shvm = Path(r.stdout.strip().splitlines()[-1])
    t = Test(args.snakehead.resolve(), shvm.resolve(), args.kind or list(KINDS))
    with tempfile.TemporaryDirectory() as name:
        tmp = Path(name)
        odd = tmp / ODD_DIRECTORY
        odd.mkdir()
        programs = [(ROOT / p, a) for p, a in PROGRAMS]
        for own, (text, a) in OWN.items():
            (odd / own).write_text(text, encoding="utf-8")
            programs.append((odd / own, a))
        # (a build compiles with every core: two at a time)
        with ThreadPoolExecutor(2) as pool:
            for f in [pool.submit(t.program, src, a, odd / "build" / src.stem) for src, a in programs]:
                f.result()
        t.errors(tmp)
        t.project_file(tmp)
    print("ALL OK" if not t.failures else f"{len(t.failures)} FAILED")
    return 1 if t.failures else 0


if __name__ == "__main__":
    sys.exit(main())
