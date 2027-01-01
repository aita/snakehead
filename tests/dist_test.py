# SPDX-License-Identifier: MIT
"""What a release gives (tools/dist.py) works by itself, wherever it is put.

    python tests/dist_test.py [FILE...] [--no-cxx] [--jobs N]

FILE: an archive, a .deb, an .AppImage or an .app.zip; those in build/dist, else they are made there. Each is put into a directory with a
space and a letter that is not ASCII in its name, outside the repository, with an empty cache and none of Snakehead's variables set. Then:

- its files: the checksum, the licences, what README.md names, and nothing of the tests; what is the form's own (a package's control file, an app's Info.plist);
- with nothing on the PATH, neither a C++ compiler nor Python: --version, check, run, repl, test, and a bundle, which runs
  without the release; also started by a link, and from inside another Snakehead's tree, whose runtime and modules it must not take;
- with the system's C++ compilers: run and build --release (--no-cxx leaves these out), all of it for an archive, one program for the others;
- a VM built for a program (`--gc mini`), which goes to the user's cache;
- an AppImage, which is mounted read-only and elsewhere at each start: the second build finds what the first one kept, and it runs without a cache;
- after all that no file of the release has changed, and there is no other.

An .app is tried on macOS alone; elsewhere its files are made of the archive's and looked at.
"""
from __future__ import annotations

import argparse
import hashlib
import os
import plistlib
import platform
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


COREUTILS = ("mkdir", "cp", "mv", "rm", "fusermount3", "fusermount")   # (what an AppImage's first start calls)


class Placed:
    """A release put into [top]: its files' directory, how it is started, and what its PATH must have."""

    def __init__(self, file: Path, top: Path) -> None:
        self.form = "deb" if file.suffix == ".deb" else "appimage" if file.suffix == ".AppImage" else "app" if file.name.endswith(".app.zip") else "archive"
        self.env: dict[str, str] = {}
        to = top / "unpacked"
        to.mkdir()
        if self.form == "deb":
            # (its files, without installing it: that changes this machine)
            subprocess.run(["dpkg-deb", "-x", str(file), str(to)], check=True)
            self.home, self.exe = to / "usr/lib/snakehead", to / "usr/bin/snakehead"
            control = subprocess.run(["dpkg-deb", "-f", str(file)], check=True, capture_output=True, text=True).stdout
            expect(re.search(r"^Depends: libc6 \(>= ", control, re.M) is not None and re.search(r"^Recommends: clang", control, re.M) is not None, "it asks for the C library, and recommends clang")
            expect((to / "usr/share/doc" / file.name.partition("_")[0] / "copyright").is_file(), "it has a copyright file")
        elif self.form == "appimage":
            self.exe = to / file.name
            shutil.copy2(file, self.exe)
            subprocess.run([str(self.exe), "--appimage-extract"], cwd=to, check=True, stdout=subprocess.DEVNULL)
            self.home = to / "squashfs-root/usr/lib/snakehead"
            # (without a fusermount its runtime says so on standard output, and unpacks itself)
            first = subprocess.run([str(self.exe), "--version"], env={**os.environ, "HOME": str(top)}, capture_output=True, text=True)
            mounted = first.returncode == 0 and first.stdout.startswith("snakehead ")
            print(f"     {'mounted by FUSE' if mounted else 'no FUSE here: APPIMAGE_EXTRACT_AND_RUN=1'}", flush=True)
            shutil.rmtree(top / ".cache", ignore_errors=True)
            if not mounted:
                self.env["APPIMAGE_EXTRACT_AND_RUN"] = "1"
        else:
            if file.suffix == ".zip" and sys.platform == "darwin":
                subprocess.run(["ditto", "-x", "-k", str(file), str(to)], check=True)   # (with the files' modes)
            elif file.suffix == ".zip":
                with zipfile.ZipFile(file) as z:
                    z.extractall(to)
            else:
                with tarfile.open(file) as t:
                    t.extractall(to, filter="tar")
            found = list(to.iterdir())
            self.home = found[0]
            if self.form == "app":
                expect([f.name for f in found] == ["Snakehead.app"], "it is Snakehead.app")
                look_at_app(found[0])
                self.home = found[0] / "Contents/Resources/snakehead"
                verified = subprocess.run(["codesign", "--verify", "--deep", "--strict", str(found[0])], capture_output=True, text=True)
                expect(verified.returncode == 0, f"its signature holds {verified.stderr}")
            else:
                expect(len(found) == 1 and file.name in (found[0].name + ".tar.gz", found[0].name + ".zip"), f"one directory, named as the archive: {[f.name for f in found]}")
            self.exe = self.home / "bin" / f"snakehead{EXE}"


def look_at_app(app: Path) -> None:
    plist = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    expect(plist["CFBundleExecutable"] == "Snakehead" and re.fullmatch(r"\d+(\.\d+){0,2}", plist["CFBundleShortVersionString"]) is not None, "its Info.plist")
    for script in ("MacOS/Snakehead", "Resources/Snakehead.command"):
        expect(subprocess.run(["sh", "-n", str(app / "Contents" / script)]).returncode == 0, f"{script} is a script")
    # what a Terminal runs, but for the shell at its end
    r = subprocess.run([str(app / "Contents/Resources/Snakehead.command")], env={**os.environ, "SHELL": "/usr/bin/true" if os.path.exists("/usr/bin/true") else "/bin/true"}, capture_output=True, text=True)
    expect(r.returncode == 0 and r.stdout.startswith("snakehead ") and "Contents/Resources/snakehead/bin" in r.stdout, f"opened, it says how to go on: {r.stdout[-400:]}{r.stderr[-300:]}")


def app_elsewhere(archive: Path) -> None:
    """The .app of an archive's files, on a system that has no codesign."""
    sys.path.insert(0, str(ROOT / "tools"))
    import dist
    with tempfile.TemporaryDirectory(prefix="snakehead app é ") as tmp, tarfile.open(archive) as t:
        tree = {m.name.partition("/")[2]: (f.read(), bool(m.mode & 0o100)) for m in t if m.isfile() and (f := t.extractfile(m)) is not None}
        dist.lay(Path(tmp), dist.app_files(tree, "0.9.1-dev"))
        look_at_app(Path(tmp, "Snakehead.app"))


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("file", nargs="*", type=Path)
    ap.add_argument("--no-cxx", action="store_true", help="only what needs no C++ compiler")
    ap.add_argument("--jobs", type=int, default=os.cpu_count() or 2)
    a = ap.parse_args()

    def there() -> list[Path]:
        return sorted(said.with_suffix("") for said in (ROOT / "build" / "dist").glob("*.sha256"))

    files: list[Path] = a.file or there()
    if not files:
        if subprocess.run([sys.executable, str(ROOT / "tools" / "dist.py")]).returncode != 0:
            return 1
        files = there()
    for file in files:
        print(f"== {file.name}", flush=True)
        try_out(file.resolve(), a.no_cxx, a.jobs)
        if file.name.endswith(".tar.gz") and sys.platform == "linux":
            print("== the .app of the same files", flush=True)
            app_elsewhere(file)
    print("the release works by itself" if not failed else f"{failed} checks failed")
    return 1 if failed else 0


def try_out(file: Path, no_cxx: bool, processors: int) -> None:
    said = file.with_name(file.name + ".sha256").read_text(encoding="utf-8")
    expect(said == f"{hashlib.sha256(file.read_bytes()).hexdigest()}  {file.name}\n", "the checksum beside it")
    # (not under the repository, where its runtime would be found)
    with tempfile.TemporaryDirectory(prefix="snakehead dist é ", ignore_cleanup_errors=True) as tmp:
        top = Path(tmp).resolve()
        placed = Placed(file, top)
        home, snakehead = placed.home, placed.exe
        before = tree(home)

        for f in ("README.md", *(() if placed.form == "deb" else ("LICENSE", "THIRD-PARTY-NOTICES.txt")), "snakehead-release.txt", f"bin/snakehead{EXE}", "lib/standard.shbc", "lib/library-cpp/typed/made", "runtime/LICENSE-CPYTHON", "runtime/LICENSE-UNICODE",
                  "runtime/THIRD-PARTY-NOTICES.txt", "runtime/modules/snakehead.cppm", "runtime/vm/build.py", "stdlib/LICENSE-CPYTHON", "stdlib/heapq.py", "cpython-compat/snakehead/types.py"):
            expect(f in before, f"it has {f}")
        expect(f"lib/shvm{EXE}" in before and f"bin/shvm{EXE}" not in before, "the compiler has the VM in itself: shvm is there for the bundles alone")
        expect(not [f for f in before if re.match(r"runtime/(tests|bench)/|.*__pycache__", f)], "it has no tests")
        readme = (home / "README.md").read_text(encoding="utf-8")
        expect(re.search(r"\{\w*\}", readme) is None, "README.md is filled in")
        notices = (next((top / "unpacked/usr/share/doc").glob("*/copyright")) if placed.form == "deb" else home / "THIRD-PARTY-NOTICES.txt").read_text(encoding="utf-8")
        about = dict(line.split(" ", 1) for line in (home / "snakehead-release.txt").read_text(encoding="utf-8").splitlines())
        wanted = ["CPython", "Unicode Character Database", "HACL*", *(["OCaml"] if about["front"] == "ocaml" else ["OCaml's standard library"])]
        expect(all(f"{'=' * 78}\n{w}" in notices for w in wanted), f"the notices of {', '.join(wanted)}")

        work = top / "work"
        work.mkdir()
        for name, text in (("program.py", PROGRAM), ("program_part.py", PART), ("test_program.py", TESTS), ("loads.py", LOADS)):
            (work / name).write_text(text, encoding="utf-8")
        clean = {k: v for k, v in os.environ.items() if not k.upper().startswith("SNAKEHEAD") and k not in ("CXX", "PYTHON")}
        clean |= {"HOME": str(top / "user"), "XDG_CACHE_HOME": str(top / "user" / "cache"), "LOCALAPPDATA": str(top / "user" / "cache")} | placed.env
        (top / "user").mkdir()
        # nothing to be found: on Windows what the system itself has
        (top / "nothing").mkdir()
        if placed.form == "appimage":
            for tool in COREUTILS:
                if there := shutil.which(tool):
                    (top / "nothing" / tool).symlink_to(there)
        bare = {**clean, "PATH": os.path.join(os.environ["SystemRoot"], "System32") if WINDOWS else str(top / "nothing")}

        def run(*argv: str, env: dict[str, str] = bare, cwd: Path = work, exe: Path = snakehead, given: str = "") -> tuple[int, str, str]:
            # (given: also no terminal, so the REPL ends with it)
            r = subprocess.run([str(exe), *argv], cwd=cwd, env=env, input=given, capture_output=True, encoding="utf-8", timeout=1200)
            return r.returncode, r.stdout, r.stderr

        def expect_run(what: str, got: tuple[int, str, str], out: str = PRINTS) -> None:
            expect(got[0] == 0 and got[1] == out, what + ("" if got[0] == 0 and got[1] == out else f": exit status {got[0]}\n{got[1][-1500:]}{got[2][:1500]}\n[...]\n{got[2][-1500:]}"))

        expect_run("--version", run("--version"), f"snakehead {about['version']}\n")
        got = run("check", "program.py")
        expect(got[0] == 0, f"check: {got[0]} {got[2][-500:]}")
        expect_run("run, with no compiler and no Python", run("run", "program.py"))
        expect(any(f.startswith("lib/library-checked/") for f in before), "it has what the compiler made of the standard modules")
        again = sorted(p.name for p in (top / "user" / "cache" / "snakehead" / "library").glob("*/*") if p.name != "used")
        expect(not again, f"and makes none of it again: {again[:5]}")
        (work / "images").mkdir()
        got = run("build", "--lib", "--vm", "program_part.py", "-o", "images/program_part.shbc")
        expect(got[0] == 0, f"build --lib --vm: {got[0]} {got[2][-500:]}")
        got = run("run", "loads.py")
        expect_run("a program that loads a module, on the VM", got, "42\n")
        expect("compiling the standard library" not in got[2], "and the release has the standard modules compiled")
        if not WINDOWS:
            got = run("run", "program.py", env={**bare, "SNAKEHEAD_VM_JIT": "stats,1"})
            expect(got[:2] == (0, PRINTS) and re.search(r"jit: [1-9]\d* functions", got[2]) is not None, f"the VM has its JIT: {got[2][-300:]!r}")
        if sys.platform == "linux" and platform.machine() == "x86_64":
            # (MIR's JIT, off unless a run asks for it; its compiler is waited for, as the program is short)
            got = run("run", "program.py", env={**bare, "SNAKEHEAD_VM_JIT": "1", "SNAKEHEAD_VM_MIR": "1,wait,stats"})
            expect(got[:2] == (0, PRINTS) and re.search(r"mir: [1-9]\d* loops compiled", got[2]) is not None, f"and MIR's: {got[2][-300:]!r}")
            expect("mir:" not in run("run", "program.py", env={**bare, "SNAKEHEAD_VM_JIT": "stats,1"})[2], "which is off by itself")
        got = run("repl", given="print(6 * 7)\n")
        expect(got[0] == 0 and "42" in got[1], f"repl: {got[0]} {got[1][-300:]!r} {got[2][-500:]}")
        got = run("test", "test_program.py")
        expect(got[0] == 0 and "1 passed" in got[1] + got[2], f"test: {got[0]} {got[1][-500:]}{got[2][-500:]}")
        got = run("build", "program.py", "--vm", "--standalone")
        expect(got[0] == 0, f"build --vm --standalone: {got[0]} {got[2][-800:]}")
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
        expect_run("from inside another Snakehead's tree", run("run", "program.py", cwd=other))
        if not WINDOWS:   # (an AppImage by any name: also this)
            link = top / "links" / "snakehead"
            link.parent.mkdir()
            link.symlink_to(snakehead)
            expect_run("started by a link", run("run", "program.py", exe=link))

        jobs = ["--jobs", str(max(1, processors // 2))]
        cxx = "msvc" if WINDOWS else "clang"
        if placed.form == "appimage":
            nowhere = {**bare, "HOME": "/dev/null/none", "XDG_CACHE_HOME": "/dev/null/none", "SNAKEHEAD_CACHE_DIR": ""}
            expect_run("without a cache it runs from where it is mounted", run("run", "program.py", env=nowhere))
            if not no_cxx:
                kept = top / "user" / "cache" / "snakehead" / "runtime"
                expect_run("run --native --cc clang", run("run", "program.py", "--native", "--cc", "clang", "--build-dir", "build-1", *jobs, env=clean))
                first = sorted(p.name for p in kept.iterdir() if p.is_dir())
                expect_run("and again, into another directory", run("run", "program.py", "--native", "--cc", "clang", "--build-dir", "build-2", *jobs, env=clean))
                expect(len(first) == 1 and sorted(p.name for p in kept.iterdir() if p.is_dir()) == first, f"which finds the runtime that the first one built: {first}")
        elif placed.form != "archive":
            if not no_cxx:
                expect_run(f"run --native --cc {cxx}", run("run", "program.py", "--native", "--cc", cxx, *jobs, env=clean))
        elif not no_cxx:
            compilers = ["clang", "msvc"] if WINDOWS else ["clang", *(["gcc"] if sys.platform == "linux" else [])]

            def compiled(cc: str) -> list[tuple[str, tuple[int, str, str]]]:
                results = [(f"run --native --cc {cc}", run("run", "program.py", "--native", "--cc", cc, "--build-dir", f"build-{cc}", *jobs, env=clean))]
                made = run("build", "program.py", "--release", "--cc", cc, "--build-dir", f"build-{cc}", *jobs, env=clean)
                return [*results, (f"build --release --cc {cc}", run(exe=work / made[1].strip()) if made[0] == 0 else made)]

            with ThreadPoolExecutor(2) as pool:
                for results in pool.map(compiled, compilers):
                    for what, result in results:
                        expect_run(what, result)
            expect_run("a compiled program that loads a module", run("run", "loads.py", "--native", "--cc", "clang", *jobs, env=clean), "42\n")
            expect_run("run from inside another Snakehead's tree", run("run", "program.py", "--native", "--cc", "clang", *jobs, env=clean, cwd=other))
            # (python: the one that runs this)
            expect_run("a VM of its own options is built in the user's cache", run("run", "program.py", '--config=build.gc="mini"', env={**clean, "PYTHON": sys.executable}))
            expect(any(p for p in (top / "user" / "cache").rglob(f"shvm{EXE}")), "and is there")
            if sys.platform == "linux":   # (the release's VM loads bytecode alone)
                (work / "native").mkdir()
                (work / "native" / "compiled.py").write_text("def answer():\n    return 43\n", encoding="utf-8")
                (work / "compiles.py").write_text('import importlib\nimport sys\n\nsys.path.insert(0, "native")\nprint(importlib.import_module("compiled").answer())\n', encoding="utf-8")
                (work / "compiles.toml").write_text("[load]\nnative = true\n", encoding="utf-8")
                expect(run("build", "--lib", "native/compiled.py", *jobs, env=clean)[0] == 0, "a module compiled to C++")
                (work / "native" / "compiled.py").unlink()
                own = run("run", "compiles.py", env=clean)
                expect(own[0] != 0 and "native = true there builds one that has" in own[2], f"the release's VM says that it does not load that: {own}")
                expect_run("a VM that loads it is built in the user's cache", run("run", "compiles.py", "--manifest-path", "compiles.toml", env={**clean, "PYTHON": sys.executable}), "43\n")

        after = tree(home)
        expect(after == before, f"no file of the release changed: {sorted(set(after.items()) ^ set(before.items()))[:6]}")


if __name__ == "__main__":
    sys.exit(main())
