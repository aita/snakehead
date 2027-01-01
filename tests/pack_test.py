# SPDX-License-Identifier: MIT
"""snakehead build --pack (docs/design/build-kinds.md, section 7): the packed program runs as CPython runs it.

    python tests/pack_test.py [--snakehead EXE] [--shvm EXE]

.AppImage (Linux, with mksquashfs; else skipped): a program built as native and as a bundle, with an
icon and a version, moved to a path with a space and letters that are not ASCII and run without FUSE
(--appimage-extract-and-run); what is in it: the desktop entry, the icon, the notices; the same
program twice gives the same file; a program with a C library of snakehead.ffi. Then the errors of
--pack and of [application]. AppImage's runtime is fetched once into the user's cache, unless
SNAKEHEAD_APPIMAGE_RUNTIME names it.

.app (macOS): NOT RUN, here or in the CI, which have no Mac. Its structure is checked, of a bundle with the
small Mach-O executable of build_kinds_test.py in shvm's place (skipped without clang and ld64.lld).

shvm is built first (runtime/vm/build.py --ship, into build/vm-pack) unless --shvm names one.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import platform
import plistlib
import shutil
import struct
import subprocess
import sys
import tempfile
import zlib
from pathlib import Path

from build_kinds_test import MACHO, SYSTEM_LIBRARY
from oracle import require_oracle

ROOT = Path(__file__).resolve().parent.parent

APP = """import sys


def share(n: int) -> int:
    return 10 // n


print(len(sys.argv), sys.argv[1:])
print(share(len(sys.argv) - 4))
"""
READS = """from pathlib import Path

HERE = Path(__file__).parent
print((HERE / "texts" / "one.txt").read_text(encoding="utf-8"), end="")
print(HERE.as_posix().endswith("/usr/share/app"))
"""
PROJECT = '[application]\nname = "Star Chart"\nidentifier = "org.example.starchart"\nversion = "1.2.0"\nicon = "icon.png"\nterminal = true\n'
DESKTOP = """[Desktop Entry]
Type=Application
Name=Star Chart
Exec=app
Icon=org.example.starchart
Terminal=true
X-AppImage-Version=1.2.0
"""
FFI = {
    "twice.c": "int twice(int x) { return 2 * x; }\n",
    "twice.h": "int twice(int x);\n",
    "twice_build.py": 'from cffi import FFI\n\nffibuilder = FFI()\nffibuilder.cdef("int twice(int x);")\n'
                      'ffibuilder.set_source("_twice", \'#include "twice.h"\', libraries=["twice"], include_dirs=["."])\n',
    "calls.py": "from _twice import lib\n\nprint(lib.twice(21))\n",
    "snakehead.toml": '[ffi]\nbuild-files = ["twice_build.py"]\n\n[ffi.libraries]\ntwice = { linux = "./libtwice.so" }\n',
}


def png(side: int) -> bytes:
    def chunk(kind: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    rows = (b"\0" + b"\x40\x80\xc0" * side) * side
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", side, side, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))


class Test:
    def __init__(self, snakehead: Path, shvm: Path, tmp: Path) -> None:
        self.snakehead, self.shvm, self.tmp = snakehead, shvm, tmp
        self.env = dict(os.environ, SNAKEHEAD_SHVM=str(shvm), PYTHONUTF8="1")
        self.failures = 0

    def check(self, what: str, got: object, want: object) -> None:
        if got == want:
            print(f"ok   {what}", flush=True)
        else:
            self.failures += 1
            print(f"FAIL {what}: {got!r}, not {want!r}", flush=True)

    def run(self, cmd: list[str], cwd: Path, **env: str) -> subprocess.CompletedProcess[str]:
        return subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8", cwd=cwd, env={**self.env, **env},
                              stdin=subprocess.DEVNULL, timeout=600)

    def build(self, src: Path, *options: str, **env: str) -> subprocess.CompletedProcess[str]:
        return self.run([str(self.snakehead), "build", src.name, *options], src.parent, **env)

    def project(self, name: str, files: dict[str, str]) -> Path:
        there = self.tmp / name
        there.mkdir()
        for f, text in files.items():
            (there / f).write_text(text, encoding="utf-8")
        return there

    def appimage(self) -> None:
        cpu = {"AMD64": "x86_64", "arm64": "aarch64"}.get(platform.machine(), platform.machine())
        there = self.project("chart", {"app.py": APP, "snakehead.toml": PROJECT})
        (there / "icon.png").write_bytes(png(512))
        name = f"Star_Chart-1.2.0-{cpu}.AppImage"
        made = [f"build/pack/{kind}/{name}" for kind in ("native", "bundle")]
        for options, path in zip((["--native"], ["--vm", "--standalone"]), made):
            b = self.build(there / "app.py", *options, "--pack=appimage")
            self.check(f"the build of an .AppImage, {options[0]}", (b.returncode, b.stdout.splitlines()), (0, [path]))
            if b.returncode != 0:
                print(b.stderr[-2000:])
                return
            self.check("the note of the glibc needed", b.stderr.count("needs glibc 2."), 1)
        args = ["a", "\xe9 b", ""]
        py = self.run([sys.executable, "app.py", *args], there)
        self.check("CPython's exit status", py.returncode, 1)   # (ZeroDivisionError: three arguments)
        for kind, path in zip(("native", "bundle"), made):
            moved = self.tmp / "a dir \xe9" / f"{kind} moved.AppImage"
            moved.parent.mkdir(exist_ok=True)
            shutil.copy(there / path, moved)
            r = self.run([str(moved), "--appimage-extract-and-run", *args], self.tmp)
            self.check(f"{kind}: the output", (r.returncode, r.stdout), (py.returncode, py.stdout))
            self.check(f"{kind}: the report's end", r.stderr.splitlines()[-1:], py.stderr.splitlines()[-1:])
            self.check(f"{kind}: the report's lines", [x for x in r.stderr.splitlines() if "File" in x],
                       ['  File "app.py", line 9, in <module>', '  File "app.py", line 5, in share'])
            (there / (kind + "-inside")).mkdir()
            self.run([str(moved), "--appimage-extract"], there / (kind + "-inside"))
            root = there / (kind + "-inside") / "squashfs-root"
            self.check(f"{kind}: the desktop entry", (root / "org.example.starchart.desktop").read_text(encoding="utf-8"), DESKTOP)
            icons = [root / "org.example.starchart.png", root / ".DirIcon", root / "usr/share/icons/hicolor/512x512/apps/org.example.starchart.png"]
            self.check(f"{kind}: the icons", [i.read_bytes() == png(512) for i in icons], [True] * 3)
            self.check(f"{kind}: AppRun", os.readlink(root / "AppRun"), "usr/bin/app")
            self.check(f"{kind}: the C++ library is linked in", b"libstdc++.so" in (root / "usr/bin/app").read_bytes(), False)
            notices = (root / "usr/share/doc/app/THIRD-PARTY-NOTICES.txt").read_text(encoding="utf-8")
            want = "\n".join((ROOT / "runtime" / f).read_text(encoding="utf-8") for f in ("THIRD-PARTY-NOTICES.txt", "pack/APPIMAGE-NOTICES.txt"))
            self.check(f"{kind}: the notices", (notices == want, (there / path).with_name("THIRD-PARTY-NOTICES.txt").read_text(encoding="utf-8") == want), (True, True))
        shutil.rmtree(there / "build" / "pack")
        b = self.build(there / "app.py", "--vm", "--standalone", "--pack=appimage", SOURCE_DATE_EPOCH="1000000000")
        self.check("SOURCE_DATE_EPOCH", (b.returncode, sorted(p.name for p in (there / made[1]).parent.iterdir())), (0, [name, "THIRD-PARTY-NOTICES.txt"]))
        first = hashlib.sha256((there / made[1]).read_bytes()).hexdigest()
        self.build(there / "app.py", "--vm", "--standalone", "--pack=appimage")
        self.check("the same program, the same file", hashlib.sha256((there / made[1]).read_bytes()).hexdigest(), first)
        b = self.build(there / "app.py", "--vm", "--standalone", "--pack=file,appimage")
        self.check("two packings", b.stdout.splitlines(), [f"build/bundle-linux-{cpu}/app", made[1]])

        b = self.build(there / "app.py", "--vm", "--standalone", "--pack=appimage", "-o", "Chart.AppImage")
        self.check("-o", (b.stdout.splitlines(), (there / "Chart.AppImage").read_bytes() == (there / made[1]).read_bytes(), os.access(there / "Chart.AppImage", os.X_OK)),
                   (["Chart.AppImage"], True, True))
        b = self.build(there / "app.py", "--vm", "--standalone", "--pack=file,appimage", "-o", "one")
        self.check("two packings to one file", (b.returncode, b.stderr.strip().endswith("-o one: several files are built, so it takes a directory: -o one/")), (1, True))
        # its data, found by __file__ inside the .AppImage
        data = self.project("data", {"app.py": READS, "snakehead.toml": '[application]\nname = "Reads"\ndata = ["texts"]\n'})
        (data / "texts").mkdir()
        (data / "texts" / "one.txt").write_text("one\n", encoding="utf-8")
        status = [self.build(data / "app.py", *options, "--pack=appimage").returncode for options in (["--native"], ["--vm", "--standalone"])]
        shutil.move(data / "build" / "pack", self.tmp / "data packed")
        shutil.rmtree(data)
        for kind in ("native", "bundle"):
            r = self.run([str(self.tmp / "data packed" / kind / f"Reads-{cpu}.AppImage"), "--appimage-extract-and-run"], self.tmp)
            self.check(f"{kind}: its data", (status, r.returncode, r.stdout), ([0, 0], 0, "one\nTrue\n"))

        ffi = self.project("ffi", FFI)
        subprocess.run(["clang", "-shared", "-fPIC", "twice.c", "-o", "libtwice.so"], cwd=ffi, check=True)
        b = self.build(ffi / "calls.py", "--pack=appimage")
        self.check("a build with a C library", b.returncode, 0)
        if b.returncode != 0:
            print(b.stderr[-2000:])
            return
        # a library that the linker finds by its name is not in it, and the build says so
        (ffi / "one.c").write_text("int one(void) { return 1; }\n", encoding="utf-8")
        subprocess.run(["clang", "-shared", "-fPIC", "-Wl,-soname,libone.so.3", "one.c", "-o", "libone.so"], cwd=ffi, check=True)
        project = (ffi / "snakehead.toml").read_text(encoding="utf-8")
        (ffi / "snakehead.toml").write_text(project + '[host]\nlibraries = ["-lone"]\n', encoding="utf-8")
        named = self.build(ffi / "calls.py", "--pack=appimage", SNAKEHEAD_LINK_FLAGS=f"-L{ffi} -Wl,--no-as-needed")
        self.check("a library linked by its name", (named.returncode, "needs libone.so.3 where it runs, which is not in it" in named.stderr), (0, True))
        (ffi / "snakehead.toml").write_text(project, encoding="utf-8")
        b = self.build(ffi / "calls.py", "--pack=appimage")
        moved = self.tmp / "calls.AppImage"
        shutil.copy(ffi / b.stdout.strip(), moved)
        shutil.rmtree(ffi)   # (the library is the one inside)
        r = self.run([str(moved), "--appimage-extract-and-run"], self.tmp)
        self.check("a program with a C library", (r.returncode, r.stdout, r.stderr), (0, "42\n", ""))

    def app(self) -> None:
        linker = shutil.which("ld64.lld") or shutil.which("ld64.lld-18")
        if linker is None or shutil.which("clang") is None:
            print("skip .app (no clang or no ld64.lld)")
            return
        data = self.shvm.read_bytes()
        (version,) = struct.unpack_from("<I", data, data.find(b"SHVM-SLOT-") + 20)
        there = self.project("mac", {"vm.c": MACHO % version, "libSystem.tbd": SYSTEM_LIBRARY, "app.py": APP,
                                     "snakehead.toml": PROJECT.replace("terminal = true", "terminal = false").replace("Star Chart", "Star & Chart")
                                     .replace("icon = ", 'data = ["notes"]\nicon = ')})
        (there / "notes").mkdir()
        (there / "notes" / "read.txt").write_text("read\n", encoding="utf-8")
        (there / "icon.png").write_bytes(png(1024))
        subprocess.run(["clang", "--target=arm64-apple-macos11", "-c", "vm.c", "-o", "vm.o"], cwd=there, check=True)
        subprocess.run([linker, "-arch", "arm64", "-platform_version", "macos", "11.0", "11.0", "-adhoc_codesign", "vm.o", "libSystem.tbd", "-o", "vm"],
                       cwd=there, check=True)
        b = self.build(there / "app.py", "--vm", "--standalone", "--pack=app", f'--config=vm.path={json.dumps(str(there / "vm"))}')
        made = "build/pack/bundle/Star & Chart.app"
        self.check(".app: the build", (b.returncode, b.stdout.splitlines()), (0, [made]))
        if b.returncode != 0:
            print(b.stderr[-2000:])
            return
        if not Path("/usr/bin/codesign").exists():
            self.check(".app: the note that it is not signed", f"note: {made} is not signed" in b.stderr, True)
        inside = there / made / "Contents"
        self.check(".app: its files", sorted(p.relative_to(inside).as_posix() for p in inside.rglob("*") if p.is_file()),
                   ["Info.plist", "MacOS/app", "PkgInfo", "Resources/THIRD-PARTY-NOTICES.txt", "Resources/icon.icns", "Resources/notes/read.txt"])
        self.check(".app: Info.plist", plistlib.loads((inside / "Info.plist").read_bytes()), {
            "CFBundleDevelopmentRegion": "en", "CFBundleExecutable": "app", "CFBundleIdentifier": "org.example.starchart",
            "CFBundleInfoDictionaryVersion": "6.0", "CFBundleName": "Star & Chart", "CFBundleDisplayName": "Star & Chart",
            "CFBundlePackageType": "APPL", "CFBundleShortVersionString": "1.2.0", "CFBundleVersion": "1.2.0",
            "CFBundleIconFile": "icon", "LSMinimumSystemVersion": "11.0", "NSHighResolutionCapable": True})
        picture = png(1024)
        self.check(".app: the icon", (inside / "Resources/icon.icns").read_bytes() ==
                   b"icns" + struct.pack(">I", len(picture) + 16) + b"ic10" + struct.pack(">I", len(picture) + 8) + picture, True)
        self.check(".app: the executable", ((inside / "MacOS/app").read_bytes() == (there / "build/bundle-macos-aarch64/app").read_bytes(),
                                            os.access(inside / "MacOS/app", os.X_OK)), (True, True))

    def errors(self, packs: bool) -> None:
        there = self.project("errors", {"app.py": APP})
        app = there / "app.py"

        def refused(what: str, error: str, *options: str, **env: str) -> None:
            b = self.build(app, *options, **env)
            self.check(what, (b.returncode, b.stderr.splitlines()[-1:]), (1, [error]))

        def project(what: str, text: str, error: str) -> None:
            (there / "snakehead.toml").write_text(text + "\n", encoding="utf-8")
            b = self.build(app, "--vm", "--standalone", "--pack=appimage")
            self.check(what, (b.returncode, b.stderr.strip().endswith(error)), (1, True))
            (there / "snakehead.toml").unlink()

        refused("an unknown packing", 'snakehead: error: --pack takes file, appimage, app, or several with commas, not "zip"', "--pack=zip")
        refused("bytecode packed", "snakehead: error: --pack=appimage packs an executable: --vm makes none", "--vm", "--pack=appimage")
        project("an identifier", '[application]\nidentifier = "star chart"', "identifier in [application] must be names with dots between, of letters, digits and -, as org.example.app")
        project("an unknown argument", '[application]\ntitle = "x"', "there is no title in [application]: it has name, identifier, version, icon, data, terminal")
        project("an unknown pack=", '[build]\npack = "zip"', 'pack in [build] takes "file", "appimage" or "app", or an array of them, not "zip"')
        def app_needs(what: str, text: str, error: str) -> None:
            (there / "snakehead.toml").write_text(text + "\n", encoding="utf-8")
            refused(what, f"snakehead: error: {error}", "--vm", "--standalone", "--pack=app")
            (there / "snakehead.toml").unlink()

        linked = '[host]\nlibraries = ["lib/libone.so.2", "m", "two.a"]'
        why = ("--pack={}: libraries in [host] links libone.so.2, and a shared library linked so is not packed: link the static one "
               "(libone.a), or call it through snakehead.ffi, whose libraries are packed")
        (there / "snakehead.toml").write_text(linked + "\n", encoding="utf-8")
        refused("a shared library of libraries in [host]", "snakehead: error: " + why.format("app"), "--native", "--pack=app")
        (there / "snakehead.toml").unlink()
        app_needs(".app without a name", '', "--pack=app needs name in [application] of snakehead.toml")
        app_needs(".app without an identifier", '[application]\nname = "A"', "--pack=app needs identifier in [application] of snakehead.toml")
        whole = '[application]\nname = "A"\nidentifier = "org.example.a"\nversion = "{}"\nterminal = {}'
        app_needs(".app of a version in words", whole.format("1.2-beta", "false"),
                  '--pack=app: macOS takes a version of one to three numbers with dots between, not "1.2-beta"')
        app_needs(".app of a terminal program", whole.format("1.2", "true"), "--pack=app: an .app has no terminal when it is started from "
                  "the Finder: ship a terminal program as the executable itself (--pack=file)")
        if packs:
            app_needs(".app of Linux's executable", whole.format("1.2", "false"),
                      f"--pack=app is for macOS, and build/bundle-linux-{platform.machine()}/app is for linux")
            (there / "small.png").write_bytes(png(64))
            project("a small icon", '[application]\nicon = "small.png"', "small.png is 64 x 64 pixels: 512 x 512 or 1024 x 1024 are taken")
            project("an icon that is no PNG", '[application]\nicon = "app.py"', "app.py is not a PNG file")
            r = self.build(app, "--vm", "--standalone", "--pack=appimage", SNAKEHEAD_APPIMAGE_RUNTIME=str(app))
            self.check("another file as the runtime", (r.returncode, "is not AppImage's runtime-" in r.stderr), (1, True))
            empty = self.tmp / "empty"
            empty.mkdir()
            refused("no mksquashfs", "snakehead: error: --pack=appimage needs mksquashfs, which was not found: install the package "
                    "squashfs-tools (Debian, Ubuntu: apt install squashfs-tools)", "--vm", "--standalone", "--pack=appimage", PATH=str(empty))


def main() -> int:
    ap = argparse.ArgumentParser(description="snakehead build --pack")
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--shvm", type=Path)
    args = ap.parse_args()
    require_oracle("tests/pack_test.py")
    shvm = args.shvm
    if shvm is None:
        r = subprocess.run([sys.executable, str(ROOT / "runtime" / "vm" / "build.py"), "--ship", "-o", str(ROOT / "build" / "vm-pack")], capture_output=True, text=True)
        if r.returncode != 0:
            print(r.stdout + r.stderr + "FAIL: shvm does not build")
            return 1
        shvm = Path(r.stdout.strip().splitlines()[-1])
    with tempfile.TemporaryDirectory() as name:
        t = Test(args.snakehead.resolve(), shvm.resolve(), Path(name))
        appimages = sys.platform == "linux" and shutil.which("mksquashfs") is not None
        if appimages:
            t.appimage()
        else:
            print("skip .AppImage (it needs Linux and mksquashfs)")
        t.app()
        t.errors(appimages)
    print("ALL OK" if t.failures == 0 else f"{t.failures} FAILED")
    return 1 if t.failures else 0


if __name__ == "__main__":
    sys.exit(main())
