# SPDX-License-Identifier: MIT
"""The C libraries of standard modules (docs/design/native-libs.md): where a build takes one from.

A program that imports zlib, and one that imports sqlite3, is built with each --c-libs mode: the system's library, its static one,
the pinned sources; it must run alike, need the shared library or not, and carry the library's
notice when its code is in it. Then what goes wrong: no library and no sources, an archive that is not
the one known, a shvm without the module. A program without the module must build where nothing of
the library is there.

    python tests/native_test.py [--cc clang] [--snakehead PATH] [--fetch]

The sources come from SNAKEHEAD_NATIVE_SOURCES, or with --fetch from the network; with neither the
checks that need them are skipped, and say so. With --cc msvc: the sources alone, by --c-libs=source and by
auto (Windows has no usual place for a library, and its register VM is not built there).
"""
from __future__ import annotations

import argparse
import hashlib
import os
import re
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
        print(isinstance(row, tuple) and [v == 1 for v in row if isinstance(v, int)] == [True])
    print("May you find forgiveness" in third_party_notices())


if __name__ == "__main__":
    main()
'''
BZIP2 = '''import bz2

from snakehead import third_party_notices

print(bz2.decompress(bz2.compress(b"text " * 50)) == b"text " * 50)
print("Julian R Seward" in third_party_notices())
'''
XZ = '''import lzma

from snakehead import third_party_notices

print(lzma.decompress(lzma.compress(b"text " * 50)) == b"text " * 50)
print("The XZ Utils authors" in third_party_notices())
'''
ZSTD = '''from compression import zstd

from snakehead import third_party_notices

print(zstd.decompress(zstd.compress(b"text " * 50)) == b"text " * 50)
print("For Zstandard software" in third_party_notices() and "Yuta Mori" in third_party_notices())
'''
BOTH = '''import sqlite3
import zlib

for row in sqlite3.connect(":memory:").execute("select 6 * 7"):
    if isinstance(row, tuple):
        print([v for v in row if isinstance(v, int)], zlib.crc32(b"both"))
'''
# what is no handle of the library's in a module's private field: an error, not a crash
HANDLES = '''# snakehead: mode=python
import sqlite3
import zlib
from typing import Any


def put(o: Any, name: str, handle: Any) -> None:
    """(a private name of a standard module's is no attribute that a program reaches by its written name: a Connection takes one of the program's beside it)"""
    try:
        setattr(o, name, handle)
        print("no error")
    except AttributeError:
        print("AttributeError")


def tried(handle: Any) -> None:
    c = zlib.compressobj()
    con = sqlite3.connect(":memory:")
    put(c, "_stream", handle)
    put(con, "_handle", handle)
    print(len(c.compress(b"x")), con.execute("select 1").fetchall())
    setattr(con, "_snk_handle", handle)  # the name that the field has in the module's code
    for step in range(3):
        try:
            if step == 0:
                con.execute("select 1")
            elif step == 1:
                con.interrupt()
            else:
                con.commit()
            print("no error")
        except TypeError:
            print("TypeError")


tried(12345678901234)
tried("a str that is long enough to be an object")
tried(None)
tried(sqlite3.connect(":memory:"))
try:
    zlib._Compress(getattr(sqlite3.connect(":memory:"), "_snk_handle")).flush()
except TypeError:
    print("TypeError")
# (typeshed has no such class: tests/cases/std_zlib.py cannot name it) an argument is looked at before the stream's end is
z = zlib._ZlibDecompressor()
z.decompress(zlib.compress(b"x"))
for limit in (5, 2**70):
    try:
        z.decompress(b"", limit)
    except (EOFError, OverflowError) as e:
        print(type(e).__name__)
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
        (tmp / "bzip2.py").write_text(BZIP2)
        (tmp / "xz.py").write_text(XZ)
        (tmp / "zst.py").write_text(ZSTD)
        (tmp / "handles.py").write_text(HANDLES)
        (tmp / "hash.py").write_text('import hashlib\n\nfrom snakehead import third_party_notices\n\n'
                                     'print(hashlib.sha256(b"abc").hexdigest())\nprint("INRIA, CMU and Microsoft" in third_party_notices())\n')
        (tmp / "plain.py").write_text('print("plain")\n')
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
        self.built("bzip2.py", mode, "libbz2.so", "Julian R Seward", ["True", str(inside)], shared, inside)
        self.built("xz.py", mode, "liblzma.so", "The XZ Utils authors", ["True", str(inside)], shared, inside)
        self.built("zst.py", mode, "libzstd.so", "For Zstandard software", ["True", str(inside)], shared, inside)
        self.built("db.py", mode, "libsqlite3.so", "May you find forgiveness", ["True", str(inside)], shared, inside)

    def built(self, program: str, mode: str, library: str, licence: str, output: list[str], shared: bool, inside: bool) -> None:
        out = self.tmp / ("build-" + program + "-" + mode)
        r = self.run("build", program, "--cc", self.cc, f'--config=build.c-libs="{mode}"', "--build-dir", str(out))
        if r.returncode != 0:
            self.check(f"{program} --c-libs={mode} builds", False, r.stdout + r.stderr)
            return
        exe = self.tmp / r.stdout.strip().splitlines()[-1]
        ran = subprocess.run([str(exe)], capture_output=True, text=True)
        self.check(f"{program} --c-libs={mode}: the program's output, the library's notice {'in' if inside else 'not in'} it",
                   ran.stdout.split() == output, ran.stdout + ran.stderr)
        needed = "" if self.cc == "msvc" else subprocess.run(["readelf", "-d", str(exe)], capture_output=True, text=True).stdout
        self.check(f"{program} --c-libs={mode}: {'needs' if shared else 'does not need'} {library}", (library in needed) == shared, needed)
        notices = (exe.parent / "THIRD-PARTY-NOTICES.txt").read_text()
        self.check(f"{program} --c-libs={mode}: THIRD-PARTY-NOTICES.txt", (licence in notices) == inside)
        again = self.run("build", program, "--cc", self.cc, f'--config=build.c-libs="{mode}"', "--build-dir", str(out), "-v")
        self.check(f"{program} --c-libs={mode}: a second build does nothing", "compile" not in again.stdout and "link" not in again.stdout
                   and (exe.parent / "THIRD-PARTY-NOTICES.txt").read_text() == notices, again.stdout + again.stderr)


    def static_by_pkg_config(self) -> None:
        """A libz.pc that names a libz.a: the library's code is in the program, whatever was asked; and
        another libz.a put there is linked."""
        real = subprocess.run([self.cc, "-print-file-name=libz.a"], capture_output=True, text=True).stdout.strip()
        here = self.tmp / "own"
        here.mkdir()
        archive = here / "libz.a"
        archive.write_bytes(Path(real).read_bytes())
        env = {"PKG_CONFIG_LIBDIR": str(here)}
        for libs in (str(archive), f"-L{here} -lz"):
            (here / "zlib.pc").write_text(f"Name: zlib\nDescription: zlib\nVersion: 1\nLibs: {libs}\nCflags:\n")
            for mode in ("auto", "system"):
                out = self.tmp / "build-pc"
                r = self.run("run", "--native", "app.py", "--cc", self.cc, f'--config=build.c-libs="{mode}"', "--build-dir", str(out), env=env)
                notices = "".join(f.read_text() for f in out.rglob("THIRD-PARTY-NOTICES.txt"))
                self.check(f'--config=build.c-libs="{mode} with a zlib.pc of {libs.split()[-1][-6:]}, a static library: its notice is in the program and beside it"',
                           r.stdout.split()[-1:] == ["True"] and "Jean-loup Gailly" in notices, r.stdout + r.stderr)
        build = ("build", "app.py", "--cc", self.cc, "--build-dir", str(out), "-v")
        self.run(*build, env=env)
        same = self.run(*build, env=env).stdout
        (self.tmp / "extra.c").write_text("int another_version;\n")
        subprocess.run([self.cc, "-c", "extra.c"], cwd=self.tmp, check=True)
        subprocess.run(["ar", "r", str(archive), "extra.o"], cwd=self.tmp, check=True, capture_output=True)
        again = self.run(*build, env=env).stdout
        self.check("another libz.a in its place: linked again", "link" not in same and "link app.exe" in again, same + again)

    def one_directory(self) -> None:
        """Programs built into one directory have one notices file."""
        for program in ("app.py", "plain.py", "db.py", "plain.py"):
            self.run("build", program, "--cc", self.cc, '--config=build.c-libs="static"', "--build-dir", "build-one")
        notices = "".join(f.read_text() for f in (self.tmp / "build-one").rglob("THIRD-PARTY-NOTICES.txt"))
        self.check("programs in one directory: the notices of all of them", "Jean-loup Gailly" in notices and "May you find forgiveness" in notices)

    def handles(self) -> None:
        for argv in (("run", "--native", "handles.py", "--cc", self.cc), ("run", "handles.py")):
            r = self.run(*argv)
            self.check(f"{" ".join(argv[:2])}: a private field's written name does not reach it, and no handle of the library's in it is a TypeError", r.returncode == 0 and r.stdout.splitlines() == (["AttributeError", "no error", "2 [(1,)]"] + ["TypeError"] * 3) * 4 + ["TypeError", "EOFError", "OverflowError"],
                       r.stdout + r.stderr)

    def damaged_cache(self) -> None:
        store = self.tmp / "cache-damaged"
        (store / "native").mkdir(parents=True)
        (store / "native" / ARCHIVE).write_bytes(b"half of it")
        r = self.run("run", "--native", "app.py", "--cc", self.cc, '--config=build.c-libs="source"', "--build-dir", "b5", env={"SNAKEHEAD_CACHE_DIR": str(store), "SNAKEHEAD_NATIVE_SOURCES": ""})
        self.check("a damaged archive in the cache is fetched again", r.returncode == 0 and "note: fetching zlib" in r.stderr, r.stdout + r.stderr)


def zlib_crc() -> int:
    return zlib.crc32(b"one library, from anywhere " * 50)


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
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
            print("skipped --c-libs=source: no SNAKEHEAD_NATIVE_SOURCES, and no --fetch")

        if msvc:
            print("ALL OK" if c.failures == 0 else f"{c.failures} failure(s)")
            return 1 if c.failures else 0

        c.static_by_pkg_config()
        c.one_directory()
        c.handles()
        r = c.run("run", "--native", "hash.py", "--cc", args.cc, '--config=build.c-libs="system"')
        c.check("hashlib's library is in the repository: nothing to find, its licence in the program",
                r.returncode == 0 and r.stdout.split() == [hashlib.sha256(b"abc").hexdigest(), "True"], r.stdout + r.stderr)
        if args.fetch:
            c.damaged_cache()

        # nothing there
        r = c.run("build", "app.py", "--cc", args.cc, '--config=build.c-libs="system"', "--build-dir", "b1", env=c.nothing)
        c.check("no library: an error at the import, that says what to install",
                r.returncode == 1 and r.stderr.startswith("app.py:1:8: error: import of zlib: the library zlib was not found: install it (")
                and "zlib1g-dev" in r.stderr, r.stderr)
        (Path(tmp) / "https.py").write_text("# snakehead: mode=python\nfrom urllib.request import urlopen\nprint(urlopen)\n", encoding="utf-8")
        r = c.run("build", "https.py", "--cc", args.cc, "-o", "b1", env=c.nothing)
        c.check("no OpenSSL: an error at the import that needs it, that says what to install",
                r.returncode == 1 and re.sub(r"^note: compiling the standard library [^\n]*\n", "", r.stderr).startswith("https.py:2:1: error: https and TLS need OpenSSL 3, which was not found: install it (")
                and "libssl-dev" in r.stderr, r.stderr)
        empty = Path(tmp) / "empty"
        empty.mkdir()
        r = c.run("build", "app.py", "--cc", args.cc, "--build-dir", "b2", env={**c.nothing, "SNAKEHEAD_NATIVE_SOURCES": str(empty), "SNAKEHEAD_CACHE_DIR": str(Path(tmp) / "cache")})
        c.check("no library and no sources: what to install, or where to put the archive",
                r.returncode == 1 and "could not be fetched" in r.stderr and ARCHIVE in r.stderr, r.stderr)
        (empty / ARCHIVE).write_bytes(b"something else")
        r = c.run("build", "app.py", "--cc", args.cc, '--config=build.c-libs="source"', "--build-dir", "b3",
                  env={"SNAKEHEAD_NATIVE_SOURCES": str(empty), "SNAKEHEAD_CACHE_DIR": str(Path(tmp) / "cache")})
        c.check("another archive: refused", r.returncode == 1 and "its SHA-256 is" in r.stderr, r.stderr)
        r = c.run("check", "app.py", env=c.nothing)
        c.check("check needs no library", r.returncode == 0, r.stderr)

        # a program without the module: no word of zlib
        r = c.run("run", "--native", "plain.py", "--cc", args.cc, "--build-dir", "b4", "-v", env={"PKG_CONFIG_LIBDIR": str(empty)})
        c.check("a program without zlib is built without it", r.returncode == 0 and "plain" in r.stdout and "zlib" not in r.stdout + r.stderr,
                r.stdout + r.stderr)

        # the register VM: shvm built with the module, and one without
        r = c.run("run", "app.py")
        c.check("the VM runs it", r.returncode == 0 and r.stdout.split()[:2] == ["True", str(zlib_crc())], r.stdout + r.stderr)
        r = c.run("run", "both.py")
        c.check("the VM runs a program with two such modules", r.returncode == 0 and r.stdout.split() == ["[42]", str(zlib.crc32(b"both"))], r.stdout + r.stderr)
        plain = subprocess.run([sys.executable, str(ROOT / "runtime" / "vm" / "build.py")], capture_output=True, text=True).stdout.strip()
        r = subprocess.run([plain, str(Path(tmp) / "build" / "bytecode" / "app.shbc")], capture_output=True, text=True)
        c.check("a shvm without zlib refuses the image", r.returncode != 0
                and "this image needs the module zlib: build shvm with --native zlib" in r.stdout + r.stderr, r.stdout + r.stderr)
    print("ALL OK" if c.failures == 0 else f"{c.failures} failure(s)")
    return 1 if c.failures else 0


if __name__ == "__main__":
    sys.exit(main())
