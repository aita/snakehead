# SPDX-License-Identifier: MIT
"""The C libraries of standard modules (docs/design/native-libs.md): where a build takes one from.

A program that imports zlib, and one that imports sqlite3, is built with each --libs mode: the system's library, its static one,
the pinned sources; it must run alike, need the shared library or not, and carry the library's
notice when its code is in it. Then what goes wrong: no library and no sources, an archive that is not
the one known, a shvm without the module. A program without the module must build where nothing of
the library is there.

    python tests/native_test.py [--cc clang] [--snakehead PATH] [--fetch]

The sources come from SNAKEHEAD_NATIVE_SOURCES, or with --fetch from the network; with neither the
checks that need them are skipped, and say so. With --cc msvc: the sources alone, by --libs=source and by
auto (Windows has no usual place for a library, and its register VM is not built there).
"""
from __future__ import annotations

import argparse
import os
import subprocess
import sys
import tempfile
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PROGRAM = '''import zlib

from snakehead import third_party_notices


def main() -> None:
    data = b"one library, from anywhere " * 50
    print(zlib.decompress(zlib.compress(data)) == data, zlib.crc32(data))
    print("Jean-loup Gailly" in third_party_notices())


if __name__ == "__main__":
    main()
'''
DATABASE = '''import sqlite3

from snakehead import third_party_notices


def main() -> None:
    con = sqlite3.connect(":memory:")
    con.execute("create table t (n int)")
    con.executemany("insert into t values (?)", [(n,) for n in range(100)])
    for row in con.execute("select sum(n) = 4950 from t"):
        print([v == 1 for v in row if isinstance(v, int)] == [True])
    print("May you find forgiveness" in third_party_notices())


if __name__ == "__main__":
    main()
'''
BOTH = '''import sqlite3
import zlib

for row in sqlite3.connect(":memory:").execute("select 6 * 7"):
    print([v for v in row if isinstance(v, int)], zlib.crc32(b"both"))
'''
ARCHIVE = "zlib-1.3.2.tar.gz"


class Checks:
    def __init__(self, snakehead: Path, cc: str, tmp: Path) -> None:
        self.snakehead, self.cc, self.tmp = snakehead, cc, tmp
        self.failures = 0
        self.program = tmp / "app.py"
        self.program.write_text(PROGRAM)
        (tmp / "db.py").write_text(DATABASE)
        (tmp / "both.py").write_text(BOTH)
        # no C library to be found: an empty pkg-config path and an empty system (the search comes
        # before anything is compiled for the program)
        self.nothing = {"PKG_CONFIG_LIBDIR": str(tmp / "none"), "PKG_CONFIG_PATH": "", "SNAKEHEAD_CLANG_FLAGS": f"--sysroot={tmp / 'none'}"}

    def run(self, *argv: str, env: dict[str, str] | None = None) -> subprocess.CompletedProcess[str]:
        return subprocess.run([str(self.snakehead), *argv], capture_output=True, text=True, cwd=self.tmp,
                              env={**os.environ, **(env or {})}, stdin=subprocess.DEVNULL)

    def check(self, what: str, ok: bool, shown: str = "") -> None:
        print(("ok   " if ok else "FAIL ") + what)
        if not ok:
            self.failures += 1
            print(shown)

    def mode(self, mode: str, shared: bool, inside: bool) -> None:
        self.built("app.py", mode, "libz.so", "Jean-loup Gailly", ["True", str(zlib_crc()), str(inside)], shared, inside)
        self.built("db.py", mode, "libsqlite3.so", "May you find forgiveness", ["True", str(inside)], shared, inside)

    def built(self, program: str, mode: str, library: str, licence: str, output: list[str], shared: bool, inside: bool) -> None:
        out = self.tmp / ("build-" + program + "-" + mode)
        r = self.run("build", program, "--cc", self.cc, f"--libs={mode}", "-o", str(out))
        if r.returncode != 0:
            self.check(f"{program} --libs={mode} builds", False, r.stdout + r.stderr)
            return
        exe = self.tmp / r.stdout.strip().splitlines()[-1]
        ran = subprocess.run([str(exe)], capture_output=True, text=True)
        self.check(f"{program} --libs={mode}: the program's output, the library's notice {'in' if inside else 'not in'} it",
                   ran.stdout.split() == output, ran.stdout + ran.stderr)
        needed = "" if self.cc == "msvc" else subprocess.run(["readelf", "-d", str(exe)], capture_output=True, text=True).stdout
        self.check(f"{program} --libs={mode}: {'needs' if shared else 'does not need'} {library}", (library in needed) == shared, needed)
        notices = (exe.parent / "THIRD-PARTY-NOTICES.txt").read_text()
        self.check(f"{program} --libs={mode}: THIRD-PARTY-NOTICES.txt", (licence in notices) == inside)
        again = self.run("build", program, "--cc", self.cc, f"--libs={mode}", "-o", str(out), "--explain")
        self.check(f"{program} --libs={mode}: a second build does nothing", "compile" not in again.stdout and "link" not in again.stdout
                   and (exe.parent / "THIRD-PARTY-NOTICES.txt").read_text() == notices, again.stdout + again.stderr)


def zlib_crc() -> int:
    return zlib.crc32(b"one library, from anywhere " * 50)


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "bin" / "main.exe")
    ap.add_argument("--cc", default="clang")
    ap.add_argument("--fetch", action="store_true", help="fetch the sources (without SNAKEHEAD_NATIVE_SOURCES)")
    args = ap.parse_args()
    sources = bool(os.environ.get("SNAKEHEAD_NATIVE_SOURCES")) or args.fetch
    with tempfile.TemporaryDirectory() as tmp:
        c = Checks(args.snakehead.resolve(), args.cc, Path(tmp))
        msvc = args.cc == "msvc"
        if msvc and sources:
            c.mode("auto", shared=False, inside=True)
        if not msvc:
            c.mode("system", shared=True, inside=False)
            c.mode("static", shared=False, inside=True)
        if sources:
            c.mode("source", shared=False, inside=True)
        else:
            print("skipped --libs=source: no SNAKEHEAD_NATIVE_SOURCES, and no --fetch")

        if msvc:
            print("ALL OK" if c.failures == 0 else f"{c.failures} failure(s)")
            return 1 if c.failures else 0

        # nothing there
        r = c.run("build", "app.py", "--cc", args.cc, "--libs=system", "-o", "b1", env=c.nothing)
        c.check("no library: an error at the import, that says what to install",
                r.returncode == 1 and r.stderr.startswith("app.py:1:8: error: import of zlib: the library zlib was not found: install it (")
                and "zlib1g-dev" in r.stderr, r.stderr)
        empty = Path(tmp) / "empty"
        empty.mkdir()
        r = c.run("build", "app.py", "--cc", args.cc, "-o", "b2", env={**c.nothing, "SNAKEHEAD_NATIVE_SOURCES": str(empty), "SNAKEHEAD_CACHE_DIR": str(Path(tmp) / "cache")})
        c.check("no library and no sources: what to install, or where to put the archive",
                r.returncode == 1 and "could not be fetched" in r.stderr and ARCHIVE in r.stderr, r.stderr)
        (empty / ARCHIVE).write_bytes(b"something else")
        r = c.run("build", "app.py", "--cc", args.cc, "--libs=source", "-o", "b3",
                  env={"SNAKEHEAD_NATIVE_SOURCES": str(empty), "SNAKEHEAD_CACHE_DIR": str(Path(tmp) / "cache")})
        c.check("another archive: refused", r.returncode == 1 and "its SHA-256 is" in r.stderr, r.stderr)
        r = c.run("check", "app.py", env=c.nothing)
        c.check("check needs no library", r.returncode == 0, r.stderr)

        # a program without the module: no word of zlib
        (Path(tmp) / "plain.py").write_text('print("plain")\n')
        r = c.run("run", "plain.py", "--cc", args.cc, "-o", "b4", "--explain", env={"PKG_CONFIG_LIBDIR": str(empty)})
        c.check("a program without zlib is built without it", r.returncode == 0 and "plain" in r.stdout and "zlib" not in r.stdout + r.stderr,
                r.stdout + r.stderr)

        # the register VM: shvm built with the module, and one without
        r = c.run("vm", "app.py", "--run")
        c.check("the VM runs it", r.returncode == 0 and r.stdout.split()[:2] == ["True", str(zlib_crc())], r.stdout + r.stderr)
        r = c.run("vm", "both.py", "--run")
        c.check("the VM runs a program with two such modules", r.returncode == 0 and r.stdout.split() == ["[42]", str(zlib.crc32(b"both"))], r.stdout + r.stderr)
        plain = subprocess.run([sys.executable, str(ROOT / "runtime" / "vm" / "build.py")], capture_output=True, text=True).stdout.strip()
        r = subprocess.run([plain, str(Path(tmp) / "app.shbc")], capture_output=True, text=True)
        c.check("a shvm without zlib refuses the image", r.returncode != 0
                and "this image needs the module zlib: build shvm with --native zlib" in r.stdout + r.stderr, r.stdout + r.stderr)
    print("ALL OK" if c.failures == 0 else f"{c.failures} failure(s)")
    return 1 if c.failures else 0


if __name__ == "__main__":
    sys.exit(main())
