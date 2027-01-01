# SPDX-License-Identifier: MIT
"""Programs that must stop with a given message (runtime checks that CPython has no twin of).

Each tests/expect/*/*.py starts with `# expect: TEXT`: built with Snakehead (its directory's
snakehead.toml), it must exit unsuccessfully with TEXT in its stderr. Further header lines:

- `# expect-not: TEXT`: text its stderr must not hold;
- `# expect-line: N`: the fault is reported at line N of the program (P6: a reflective
  operation's fault names the Python line of its call, not a line in the runtime);
- `# expect-cpython: EXCEPTION`: CPython, running the same file, stops with that exception at the
  same line (P3: snakehead.reflect raises what compiled code faults with), and the frames of
  its report are Snakehead's (reports.py: less what SPEC.md 8.1 allows; the message may differ).
  The CPython is 3.14, the oracle (oracle.py; --python names another 3.14 than this one, more
  than once);
- `# expect-cpython-line: any`: with expect-cpython, CPython's line is not compared (a
  RecursionError: Snakehead and CPython count different frames, SPEC.md 8.1 item 3, so the limit
  may be passed at another call of the cycle);
- `# expect-env: NAME=VALUE`: the program runs with that environment variable set
  (SNAKEHEAD_MAX_WORKERS=0, to run its jobs on the caller's thread);
- `# python: >= 3.14`: the program uses a newer CPython's API (heapq's max-heap functions); the
  oracle, 3.14, has it;
- `# expect-file: NAME`: the stop is reported in the program's module NAME (a .py beside it),
  for expect-line and CPython's line.

A file whose first line is `# expect-helper` is not a program: a module beside one, which it
imports (tests/expect/cycles: import cycles).

    python tests/expect_test.py [--cc clang] [--snakehead PATH] [--no-modules] [--python EXE ...] [--stress] [--shard K/N]

--cxx-modules builds them with C++20 modules (snakehead build --cxx-modules); the header form is the default; a program whose host API
is a C++ module must then be rejected with the error that says so, and is skipped. GCC (--cc gcc)
builds only the header form, so it is tested as with --cxx-modules=off.

--stress (clang or GCC) builds them with the shadow stack's frames and safe points, a whole
collection at each (SPEC.md 10, Snakehead 0.2: SNAKEHEAD_SHADOW_STACK=check and
SNAKEHEAD_GC_STRESS, as tests/corpus_test.py --stress), without the cache, in a directory of
their own.
"""
import argparse
import os
import re
import subprocess
import sys
from pathlib import Path

import shard
from oracle import compiled_by, require_oracle
from reports import normalize

ROOT = Path(__file__).resolve().parent.parent
# an ordinary class chosen to be held by value with which the program then does not check is the compiler's
# fault (docs/design/value-classes.md); a build falls back to objects
os.environ.setdefault("SNAKEHEAD_VALUE_CLASSES", "check")


def header(lines: list[str], key: str) -> str | None:
    """The value of a `# KEY: value` line among the file's leading comment lines."""
    for line in lines:
        if not line.startswith("#"):
            break
        m = re.match(rf"# {re.escape(key)}: (.*)", line)
        if m:
            return m.group(1)
    return None


def python_version(py: str) -> tuple[int, int]:
    """The version of the CPython at [py]."""
    r = subprocess.run([py, "-c", "import sys; print(*sys.version_info[:2])"], capture_output=True, text=True, check=True)
    major, minor = r.stdout.split()
    return (int(major), int(minor))


def reported_line(stderr: str, name: str) -> int | None:
    """The line of the innermost traceback frame in file [name]."""
    found = re.findall(rf'File "[^"]*{re.escape(name)}", line (\d+)', stderr)
    return int(found[-1]) if found else None


def frames_of(stderr: str, root: Path, cpython: bool) -> list[str]:
    """The frames of the report in [stderr] (`File ..., line N, in f`), as the corpus compares
    them (reports.py)."""
    return [ln.strip() for ln in normalize(stderr, root, cpython).splitlines() if ln.startswith('  File "')]


def distinct_frames(stderr: str, root: Path, cpython: bool) -> list[str]:
    """A RecursionError's frames, each once, in the order they first appear: the depth differs
    (SPEC.md 8.1 item 3), so how often a cycle's frames repeat and where it stops are not
    compared, but every frame the report shows is."""
    seen: list[str] = []
    for f in frames_of(stderr, root, cpython):
        if f not in seen:
            seen.append(f)
    return seen


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--cc", default="clang")
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--modules", action="store_true", help="build with C++20 modules (snakehead build --cxx-modules; the header form is the default)")
    ap.add_argument("--no-modules", action="store_true", help="the header form explicitly (the default)")
    ap.add_argument("--stress", action="store_true", help="collect at every safe point of the shadow stack (clang and GCC)")
    ap.add_argument("--python", action="append", help="a CPython for the expect-cpython lines (default: this one)")
    shard.add_option(ap)
    args = ap.parse_args()
    pythons = args.python or [sys.executable]
    for py in pythons:
        require_oracle("tests/expect_test.py", py)
    form = ["--config=build.cxx-modules=true"] if args.modules else []
    failed = 0
    skipped = 0
    cpython_checks = 0
    helpers = 0
    files = args.shard.of(sorted(p for p in (ROOT / "tests" / "expect").glob("*/*.py") if not p.name.endswith(".stubgen.py")))
    if args.stress:
        os.environ["SNAKEHEAD_SHADOW_STACK"] = os.environ.get("SNAKEHEAD_SHADOW_STACK", "check")
        os.environ["SNAKEHEAD_NO_CACHE"] = "1"
        os.environ["SNAKEHEAD_CLANG_FLAGS"] = " ".join([os.environ.get("SNAKEHEAD_CLANG_FLAGS", ""), "-DSNAKEHEAD_GC_STRESS", "-ftrivial-auto-var-init=pattern"]).strip()
    env = dict(os.environ)
    env["PYTHONPATH"] = os.pathsep.join([str(ROOT / "cpython-compat"), env.get("PYTHONPATH", "")])
    for f in files:
        lines = f.read_text(encoding="utf-8").splitlines()
        if lines and lines[0] == "# expect-helper":
            helpers += 1
            continue
        expected = header(lines, "expect")
        expected_not = header(lines, "expect-not")
        line = header(lines, "expect-line")
        cpython = header(lines, "expect-cpython")
        any_line = header(lines, "expect-cpython-line") == "any"
        needs = header(lines, "python")
        run_env = None
        set_env = header(lines, "expect-env")
        if set_env is not None:
            name, _, value = set_env.partition("=")
            run_env = dict(os.environ)
            run_env[name.strip()] = value.strip()
        m = re.fullmatch(r">= (\d+)\.(\d+)", needs) if needs is not None else None
        if needs is not None and m is None:
            print(f"FAIL {f.name}: `# python: {needs}` is not `# python: >= X.Y`")
            failed += 1
            continue
        needed = (int(m.group(1)), int(m.group(2))) if m else None
        if expected is None:
            print(f"FAIL {f.name}: no `# expect: TEXT` line")
            failed += 1
            continue
        out = ROOT / "build" / "expect" / (args.cc.split("=")[0] + ("" if args.modules else "-headers") + ("-stress" if args.stress else "") + args.shard.suffix)
        b = subprocess.run([str(args.snakehead), "build", str(f), *compiled_by(args.cc), "--build-dir", str(out), *form], capture_output=True, text=True)
        headers = not args.modules or args.cc.split("=")[0] == "gcc"
        if headers and b.returncode != 0 and "needs its host API as a header (__cpp_header__)" in b.stderr:
            skipped += 1
            continue
        if args.cc == "wasm" and b.returncode != 0 and "import of threading: a WebAssembly build has no threads" in b.stderr:
            skipped += 1
            continue
        if b.returncode != 0:
            print(f"FAIL {f.name}: build failed\n{b.stdout}{b.stderr}")
            failed += 1
            continue
        exe = b.stdout.strip().splitlines()[-1]
        cmd = ["node", exe] if exe.endswith(".js") else [exe]
        r = subprocess.run(cmd, capture_output=True, text=True, env=run_env)
        if r.returncode == 0 or expected not in r.stderr:
            print(f"FAIL {f.name}: expected a failure with {expected!r}\n  got exit {r.returncode}: {r.stderr.strip()[-400:]}")
            failed += 1
            continue
        if expected_not is not None and expected_not in r.stderr:
            print(f"FAIL {f.name}: its stderr holds {expected_not!r}\n  {r.stderr.strip()[-400:]}")
            failed += 1
            continue
        where = header(lines, "expect-file") or f.name
        at = reported_line(r.stderr, where)
        if line is not None and at != int(line):
            print(f"FAIL {f.name}: reported at line {at}, expected line {line}\n  {r.stderr.strip()[-400:]}")
            failed += 1
            continue
        if cpython is not None:
            for py in pythons:
                if needed is not None and python_version(py) < needed:
                    continue  # an older CPython has not the API the program uses
                c = subprocess.run([py, str(f)], capture_output=True, text=True, env=env, cwd=f.parent)
                last = next((ln for ln in reversed(c.stderr.strip().splitlines()) if not ln.startswith(" ")), "")   # (a message may go on, indented)
                c_at = reported_line(c.stderr, where)
                # the report's frames (reports.py: less what SPEC.md 8.1 allows); the message may
                # be Snakehead's own (a RecursionError's: each frame once)
                frames = distinct_frames if any_line else frames_of
                if frames(r.stderr, f.parent, False) != frames(c.stderr, f.parent, True):
                    print(f"FAIL {f.name}: the report's frames differ from CPython's ({py})\n"
                          f"  {frames(r.stderr, f.parent, False)}\n  CPython {frames(c.stderr, f.parent, True)}")
                    failed += 1
                    break
                if c.returncode == 0 or not re.match(rf"({re.escape(cpython)}|\w+\.{re.escape(cpython)})\b", last) or (c_at != at and not any_line):
                    at_line = "" if any_line else f" at line {at}"
                    print(f"FAIL {f.name}: CPython ({py}) should stop with {cpython}{at_line}\n"
                          f"  got exit {c.returncode} at line {c_at}: {last[-300:]}")
                    failed += 1
                    break
                cpython_checks += 1
    note = f" ({skipped} skipped: host APIs that are C++ modules, threads on WebAssembly)" if skipped else ""
    programs = len(files) - helpers
    print(f"{programs - skipped - failed} of {programs - skipped} expected stops{note}; {cpython_checks} CPython stops alike")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
