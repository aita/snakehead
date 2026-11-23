"""The corpus, compiled by snakehead, against CPython (specification 8).

    python tests/corpus_test.py [--cc clang] [--cc clang=PATH] [--cc msvc] [--cc wasm] [--snakehead PATH]

Builds every corpus program and tests/cases/* with `snakehead build` for each toolchain (default:
clang++ on PATH, the clang 23 install if present, MSVC if found, Emscripten if em++ is on PATH,
its builds run by node) and checks
that its stdout, exit status and the type of an uncaught exception equal
CPython's for the same arguments, and that the uncaught exception is reported at
CPython's line (the innermost one in the program's own file, where snakehead builds the file
CPython runs).
"""
from __future__ import annotations

import argparse
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BUILD = ROOT / "build" / "corpus"

# (name, the file CPython runs, the file snakehead builds, arguments). A file under a
# directory with a snakehead.build is built as that project says (host APIs, main).
PROGRAMS = [
    ("aobench", "corpus/aobench.py", "corpus/aobench.py", ["16", "1"]),
    ("paths", "corpus/paths.py", "corpus/paths.py", []),
    # a host API from a header (tests/hosts/counter)
    ("tally", "tests/hosts/counter/tally.py", "tests/hosts/counter/tally.py", []),
    # host entries leave nothing pending for later script code (tests/hosts/entries)
    ("entries", "tests/hosts/entries/run.py", "tests/hosts/entries/entries.py", []),
    # the collector: garbage on every step, a collection after each (tests/hosts/churn)
    ("churn", "tests/hosts/churn/run.py", "tests/hosts/churn/churn.py", []),
]

# the feature programs of the golden C++ (tests/cases), run without arguments
PROGRAMS += [(p.stem, f"tests/cases/{p.name}", f"tests/cases/{p.name}", [])
             for p in sorted((ROOT / "tests" / "cases").glob("*.py"))]

CLANG23 = Path(os.environ.get("LOCALAPPDATA", ""), "Programs", "llvm-23.1.6", "LLVM", "bin", "clang++.exe")


def exception_type(stderr: str) -> str:
    lines = [ln for ln in stderr.strip().splitlines() if ln and not ln.startswith(" ")]
    if not any(ln.startswith("Traceback") for ln in lines):
        return ""
    return lines[-1].split(":")[0]


def fault_line(stderr: str, name: str) -> int | None:
    """The line of the innermost traceback frame in the file called [name]."""
    found = None
    for m in re.finditer(r'File "([^"]*)", line (\d+)', stderr):
        if Path(m.group(1)).name == name:
            found = int(m.group(2))
    return found


# CPython finds the support package (`from snakehead import realtime`) in python/
PY_ENV = {**os.environ, "PYTHONPATH": str(ROOT / "python")}


def run(cmd: list[str], env: dict[str, str] | None = None) -> subprocess.CompletedProcess[str]:
    return subprocess.run(cmd, capture_output=True, text=True, env=env)


def default_toolchains() -> list[str]:
    out = []
    if shutil.which("clang++"):
        out.append("clang")
    if CLANG23.exists():
        out.append(f"clang={CLANG23}")
    vswhere = Path(os.environ.get("ProgramFiles(x86)", r"C:\Program Files (x86)"),
                   "Microsoft Visual Studio", "Installer", "vswhere.exe")
    if vswhere.exists():
        out.append("msvc")
    if shutil.which("em++"):
        out.append("wasm")
    return out


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--cc", action="append", default=[])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "bin" / "main.exe")
    args = ap.parse_args()
    toolchains = args.cc or default_toolchains()
    rows = ["| program | toolchain | stdout | exit status | exception | line |", "|---|---|---|---|---|---|"]
    ok = True
    # stubgen reads C++ with clang: checked when a clang toolchain is tested
    clang_tested = any(cc == "clang" or cc.startswith("clang=") for cc in toolchains)
    for project in sorted((ROOT / "tests" / "hosts").glob("*/snakehead.build")) if clang_tested else []:
        r = run([str(args.snakehead), "stubgen", "--check", "--project", str(project)])
        if r.returncode != 0:
            ok = False
            print(f"stale stubs in {project.parent}:\n{r.stdout}{r.stderr}")
    for program, py_file, snakehead_file, pargs in PROGRAMS:
        py = run([sys.executable, str(ROOT / py_file), *pargs], env=PY_ENV)
        for cc in toolchains:
            label = cc if "=" not in cc else "clang " + Path(cc.split("=", 1)[1]).parts[-4]
            cmd = [str(args.snakehead), "build", str(ROOT / snakehead_file), "--cc", cc, "-o", str(BUILD / label.replace(" ", "-"))]
            b = run(cmd)
            if b.returncode != 0:
                ok = False
                rows.append(f"| {program} | {label} | BUILD FAILED | | |")
                sys.stderr.write(b.stdout + b.stderr)
                continue
            exe = b.stdout.strip().splitlines()[-1]
            if exe.endswith(".js"):   # WebAssembly: node runs it
                r = run([os.environ.get("EMSDK_NODE") or "node", exe, *pargs])
                if "wasm offset" in r.stderr:
                    # a fault: `snakehead run` turns its wasm offset into the Python line
                    r = run([*cmd[:1], "run", *cmd[2:], "--", *pargs])
            else:
                r = run([exe, *pargs])
            # the fault's line: only where both run the same file (and it has a traceback)
            py_line = fault_line(py.stderr, Path(py_file).name) if py_file == snakehead_file else None
            line = fault_line(r.stderr, Path(snakehead_file).name) if py_line is not None else None
            same = (r.stdout == py.stdout, r.returncode == py.returncode,
                    exception_type(r.stderr) == exception_type(py.stderr), line == py_line)
            ok = ok and all(same)
            exc = exception_type(py.stderr) or "none"
            line_text = "" if py_line is None else (f"same ({py_line})" if same[3] else f"DIFFERENT ({line}, not {py_line})")
            rows.append(f"| {program} | {label} | {'same' if same[0] else 'DIFFERENT'} | "
                        f"{'same' if same[1] else 'DIFFERENT'} ({r.returncode}) | "
                        f"{'same' if same[2] else 'DIFFERENT'} ({exc}) | {line_text} |")
    print("\n".join(rows))
    print("\nAll equal." if ok else "\n**Differences found.**")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
