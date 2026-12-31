# SPDX-License-Identifier: MIT
"""A release's archive (tools/dist.py) works by itself, wherever it is unpacked.

    python tests/dist_test.py [ARCHIVE] [--no-cxx] [--jobs N]

ARCHIVE: the one in build/dist, else it is made there. It is unpacked into a directory with a space and a letter that is not ASCII
in its name, outside the repository, with an empty cache and none of Snakehead's variables set. Then:

- its files: the checksum, the licences, what README.md names, and nothing of the tests;
- with nothing on the PATH, neither a C++ compiler nor Python: --version, check, vm --run, repl, test, and a bundle, which runs
  without the archive; also started by a link, and from inside another Snakehead's tree, whose runtime and modules it must not take;
- with the system's C++ compilers: run and build --release (--no-cxx leaves these out);
- a VM built for a program (`--gc mini`), which goes to the user's cache;
- after all that no file of the archive has changed, and there is no other.
"""
from __future__ import annotations

import argparse
import hashlib
import os
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import zipfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
WINDOWS = os.name == "nt"
EXE = ".exe" if WINDOWS else ""
failed = 0

PROGRAM = '''import hashlib
import json
from dataclasses import dataclass


@dataclass
class Point:
    x: int
    y: int


def main() -> None:
    points = [Point(i, i * i) for i in range(4)]
    print(sum(p.y for p in points), json.dumps({"n": len(points)}))
    print(hashlib.sha256(b"snakehead").hexdigest()[:16], 2 ** 100)


main()
'''
PRINTS = f'14 {{"n": 4}}\n{hashlib.sha256(b"snakehead").hexdigest()[:16]} {2 ** 100}\n'
TESTS = "from program_part import double\n\n\ndef test_double() -> None:\n    assert double(4) == 8\n"
PART = "def double(n: int) -> int:\n    return 2 * n\n"
# (a module that a program loads while it runs, by the VM in the release and its compiled standard modules)
LOADS = '''import importlib
import sys

sys.path.insert(0, "images")
print(importlib.import_module("program_part").double(21))
'''


def expect(ok: bool, what: str) -> None:
    global failed
    if not ok:
        failed += 1
    print(f"{'ok  ' if ok else 'FAIL'} {what}", flush=True)


def tree(directory: Path) -> dict[str, str]:
    return {p.relative_to(directory).as_posix(): hashlib.sha256(p.read_bytes()).hexdigest() for p in sorted(directory.rglob("*")) if p.is_file()}


def unpack(archive: Path, to: Path) -> Path:
    if archive.suffix == ".zip":
        with zipfile.ZipFile(archive) as z:
            z.extractall(to)
    else:
        with tarfile.open(archive) as t:
            t.extractall(to, filter="tar")
    found = list(to.iterdir())
    expect(len(found) == 1 and archive.name.startswith(found[0].name), f"one directory, named as the archive: {[f.name for f in found]}")
    return found[0]


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("archive", nargs="?", type=Path)
    ap.add_argument("--no-cxx", action="store_true", help="only what needs no C++ compiler")
    ap.add_argument("--jobs", type=int, default=os.cpu_count() or 2)
    a = ap.parse_args()
    archive: Path | None = a.archive
    if archive is None:
        there = [p for p in (ROOT / "build" / "dist").glob("snakehead-*") if p.suffix in (".gz", ".zip")]
        if not there:
            made = subprocess.run([sys.executable, str(ROOT / "tools" / "dist.py")], stdout=subprocess.PIPE, text=True)
            if made.returncode != 0:
                return 1
            there = [Path(made.stdout.strip())]
        if len(there) != 1:
            ap.error(f"more than one archive: {', '.join(p.name for p in there)}")
        archive = there[0]
    archive = archive.resolve()

    said = archive.with_name(archive.name + ".sha256").read_text(encoding="utf-8")
    expect(said == f"{hashlib.sha256(archive.read_bytes()).hexdigest()}  {archive.name}\n", "the checksum beside the archive")
    # (not under the repository, where its runtime would be found)
    with tempfile.TemporaryDirectory(prefix="snakehead dist é ", ignore_cleanup_errors=True) as tmp:
        top = Path(tmp).resolve()
        (top / "unpacked").mkdir()
        home = unpack(archive, top / "unpacked")
        before = tree(home)
        snakehead = home / "bin" / f"snakehead{EXE}"

        for f in ("README.md", "LICENSE", "THIRD-PARTY-NOTICES.txt", "snakehead-release.txt", f"bin/snakehead{EXE}", f"bin/shvm{EXE}", "lib/standard.shbc", "runtime/LICENSE-CPYTHON", "runtime/LICENSE-UNICODE",
                  "runtime/THIRD-PARTY-NOTICES.txt", "runtime/modules/snakehead.cppm", "runtime/vm/build.py", "stdlib/LICENSE-CPYTHON", "stdlib/heapq.py", "cpython-compat/snakehead/types.py"):
            expect(f in before, f"it has {f}")
        expect(not [f for f in before if re.match(r"runtime/(tests|bench)/|.*__pycache__", f)], "it has no tests")
        readme = (home / "README.md").read_text(encoding="utf-8")
        expect(re.search(r"\{\w+\}", readme) is None, "README.md is filled in")
        notices = (home / "THIRD-PARTY-NOTICES.txt").read_text(encoding="utf-8")
        front = re.search(r"^front (.+)$", (home / "snakehead-release.txt").read_text(encoding="utf-8"), re.MULTILINE)
        wanted = ["CPython", "Unicode Character Database", "HACL*", *(["OCaml", "Yojson"] if front and front.group(1) == "ocaml" else [])]
        expect(all(f"{'=' * 78}\n{w}" in notices for w in wanted), f"the notices of {', '.join(wanted)}")

        work = top / "work"
        work.mkdir()
        for name, text in (("program.py", PROGRAM), ("program_part.py", PART), ("test_program.py", TESTS), ("loads.py", LOADS)):
            (work / name).write_text(text, encoding="utf-8")
        clean = {k: v for k, v in os.environ.items() if not k.upper().startswith("SNAKEHEAD") and k not in ("CXX", "PYTHON")}
        clean |= {"HOME": str(top / "user"), "XDG_CACHE_HOME": str(top / "user" / "cache"), "LOCALAPPDATA": str(top / "user" / "cache")}
        (top / "user").mkdir()
        # nothing to be found: on Windows what the system itself has
        (top / "nothing").mkdir()
        bare = {**clean, "PATH": os.path.join(os.environ["SystemRoot"], "System32") if WINDOWS else str(top / "nothing")}

        def run(*argv: str, env: dict[str, str] = bare, cwd: Path = work, exe: Path = snakehead, given: str = "") -> tuple[int, str, str]:
            # (given: also no terminal, so the REPL ends with it)
            r = subprocess.run([str(exe), *argv], cwd=cwd, env=env, input=given, capture_output=True, encoding="utf-8", timeout=1200)
            return r.returncode, r.stdout, r.stderr

        def expect_run(what: str, got: tuple[int, str, str], out: str = PRINTS) -> None:
            expect(got[0] == 0 and got[1] == out, what + ("" if got[0] == 0 and got[1] == out else f": exit status {got[0]}\n{got[1][-1500:]}{got[2][-1500:]}"))

        version = re.fullmatch(r"snakehead-(.+?)-(?:linux|macos|windows)-\w+", home.name)
        assert version is not None
        expect_run("--version", run("--version"), f"snakehead {version.group(1)}\n")
        got = run("check", "program.py")
        expect(got[0] == 0, f"check: {got[0]} {got[2][-500:]}")
        expect_run("vm --run, with no compiler and no Python", run("vm", "program.py", "--run"))
        (work / "images").mkdir()
        got = run("vm", "--module", "program_part.py", "-o", "images/program_part.shbc")
        expect(got[0] == 0, f"vm --module: {got[0]} {got[2][-500:]}")
        got = run("vm", "loads.py", "--run")
        expect_run("a program that loads a module, on the VM", got, "42\n")
        expect("compiling the standard library" not in got[2], "and the release has the standard modules compiled")
        got = run("repl", given="print(6 * 7)\n")
        expect(got[0] == 0 and "42" in got[1], f"repl: {got[0]} {got[1][-300:]!r} {got[2][-500:]}")
        got = run("test", "test_program.py")
        expect(got[0] == 0 and "1 passed" in got[1] + got[2], f"test: {got[0]} {got[1][-500:]}{got[2][-500:]}")
        got = run("build", "program.py", "--kind=bundle")
        expect(got[0] == 0, f"build --kind=bundle: {got[0]} {got[2][-800:]}")
        if got[0] == 0:
            alone = top / "alone"
            alone.mkdir()
            moved = Path(shutil.copy2(work / got[1].strip(), alone))
            expect_run("the bundle runs, moved elsewhere", run(exe=moved, cwd=alone))
            expect("HACL*" in (work / got[1].strip()).with_name("THIRD-PARTY-NOTICES.txt").read_text(encoding="utf-8"), "the bundle's notices have the C of its VM")
        # another Snakehead's tree around the program: its runtime and modules are not this release's
        other = top / "other"
        (other / "runtime" / "modules").mkdir(parents=True)
        (other / "stdlib").mkdir()
        (other / "runtime" / "modules" / "snakehead.cppm").write_text("#error another runtime\n", encoding="utf-8")
        (other / "stdlib" / "heapq.py").write_text("another library(\n", encoding="utf-8")
        shutil.copy(work / "program.py", other)
        expect_run("from inside another Snakehead's tree", run("vm", "program.py", "--run", cwd=other))
        if not WINDOWS:
            link = top / "links" / "snakehead"
            link.parent.mkdir()
            link.symlink_to(snakehead)
            expect_run("started by a link", run("vm", "program.py", "--run", "-o", "by_link.shbc", exe=link))

        if not a.no_cxx:
            compilers = ["clang", "msvc"] if WINDOWS else ["clang", *(["gcc"] if sys.platform == "linux" else [])]
            jobs = ["--jobs", str(max(1, a.jobs // 2))]

            def compiled(cc: str) -> list[tuple[str, tuple[int, str, str]]]:
                results = [(f"run --cc {cc}", run("run", "program.py", "--cc", cc, "-o", f"build-{cc}", *jobs, env=clean))]
                made = run("build", "program.py", "--release", "--cc", cc, "-o", f"build-{cc}", *jobs, env=clean)
                return [*results, (f"build --release --cc {cc}", run(exe=work / made[1].strip()) if made[0] == 0 else made)]

            with ThreadPoolExecutor(2) as pool:
                for results in pool.map(compiled, compilers):
                    for what, result in results:
                        expect_run(what, result)
            expect_run("a compiled program that loads a module", run("run", "loads.py", *jobs, env=clean), "42\n")
            expect_run("run from inside another Snakehead's tree", run("run", "program.py", *jobs, env=clean, cwd=other))
            # (python: the one that runs this)
            expect_run("a VM of its own options is built in the user's cache", run("vm", "program.py", "--run", "--gc", "mini", env={**clean, "PYTHON": sys.executable}))
            expect(any((top / "user" / "cache").rglob(f"shvm{EXE}")), "and is there")

        after = {f: d for f, d in tree(home).items() if "__pycache__" not in f}   # (Python writes these where it may)
        expect(after == before, f"no file of the release changed: {sorted(set(after.items()) ^ set(before.items()))[:6]}")
    print("the archive works by itself" if not failed else f"{failed} checks failed")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
