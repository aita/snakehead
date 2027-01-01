# SPDX-License-Identifier: MIT
"""What a release gives for this system: the compiler, the register VM, the runtime, the standard modules and the licences
(docs/releases.md, "The files").

    python tools/dist.py [-o DIR] [--format FORMAT]... [--front NAME]... [--build] [--compiler EXE] [--shvm EXE]
    python tools/dist.py sums DIR       # DIR/SHA256SUMS, of the files in DIR that have a .sha256, each checked against it

writes into DIR (build/dist), each with its .sha256, and prints their paths:

    archive     snakehead-VERSION-SYSTEM.tar.gz, .zip for Windows
    deb         snakehead_VERSION_amd64.deb         (Linux)
    appimage    snakehead-VERSION-x86_64.AppImage   (Linux; needs mksquashfs, and the network once)
    app         snakehead-VERSION-macos-arm64.app.zip   (macOS; signed with SNAKEHEAD_CODESIGN_IDENTITY, else ad hoc)

for the machine it runs on. The same commit gives the same files, where the executables are the same (on macOS, unsigned ones).
tests/dist_test.py tries them.

FRONTS has the compilers that can be packed. An entry says how it is built, where its executable is and whose licences that
has. All that is asked of one: it is one executable, prints "snakehead VERSION" for --version, and finds runtime/ and
stdlib/ upward from itself (compiler/ocaml/src/semantic/place_of_compiler.ml). A compiler that is bytecode with the register VM
(snakehead build --vm --standalone) is one with on_vm: its files are named snakehead-vm.
"""
from __future__ import annotations

import argparse
import gzip
import hashlib
import io
import os
import platform
import plistlib
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import time
import zipfile
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from pathlib import Path
from typing import IO

ROOT = Path(__file__).resolve().parent.parent
TEXTS = ROOT / "tools" / "release"
EXE = ".exe" if os.name == "nt" else ""


@dataclass(frozen=True)
class Front:
    build: tuple[tuple[str, ...], ...]     # the commands that make it, in the repository's root
    exe: str
    notices: tuple[str, ...]               # in tools/release: of what is linked into it
    notices_windows: tuple[str, ...] = ()  # and there also
    on_vm: bool = False                    # bytecode with the register VM, not compiled to C++ (such a file is not to be stripped)


FRONTS = {
    # translated from the OCaml and compiled by Snakehead (docs/design/self-hosting-front.md); and as bytecode with the VM in one file
    "self-host": Front((("python", "tools/self_host.py"),), "build/self-host/snakehead", ("NOTICES-SELF-HOST.txt",)),
    "self-host-vm": Front((("python", "tools/self_host.py", "--standalone", "--out", "build/self-host-vm"),), "build/self-host-vm/snakehead", ("NOTICES-SELF-HOST.txt",), on_vm=True),
    "ocaml": Front((("dune", "build", "compiler/ocaml/src/cli/main.exe"),), "_build/default/compiler/ocaml/src/cli/main.exe",
                   ("NOTICES-OCAML.txt",), ("NOTICES-OCAML-WINDOWS.txt",)),
}
# those that a release has on each system: its files are of each. (Windows: the translated one's calls of the system have not been run there yet)
RELEASED = {"linux": ("self-host",), "macos": ("self-host",), "windows": ("ocaml",)}


@dataclass(frozen=True)
class System:
    """What an archive's README.md says of its system."""
    title: str
    needs: str
    cxx: str
    cache: str = "`~/.cache/snakehead`"
    install: str = ("Unpack the archive where you like, and put its `bin` directory on the PATH, or link `bin/snakehead` into a directory that is. "
                    "Keep the files together: `bin/snakehead` finds `runtime` and `stdlib` beside `bin`, wherever that is.")
    check: str = "sha256sum --check --ignore-missing SHA256SUMS"
    first: str = "```\ntar -xzf {name}.tar.gz\n{name}/bin/snakehead --version\n```"


MACOS = "15.0"
GLIBC = (2, 38)   # the oldest C library an archive for Linux runs with: a build that asks for a later one fails here
LINUX = "clang++ (the default; with lld a release build is optimised across modules), or GCC 13 or later with `--cc gcc`."
SYSTEMS = {
    "linux-x86_64": System("Linux on x86-64", f"glibc {GLIBC[0]}.{GLIBC[1]} or later (Ubuntu 24.04, Debian 13, Fedora 39, RHEL 10 and later).", LINUX),
    "linux-arm64": System("Linux on arm64", f"glibc {GLIBC[0]}.{GLIBC[1]} or later (Ubuntu 24.04, Debian 13, Fedora 39, RHEL 10 and later).", LINUX),
    "macos-arm64": System(
        "macOS on Apple silicon", f"macOS {MACOS} or later.", "clang++ of Xcode's command line tools (`xcode-select --install`).",
        check="shasum -a 256 --check --ignore-missing SHA256SUMS",
        first="```\ntar -xzf {name}.tar.gz\n{name}/bin/snakehead --version\n```\n\nThe executables are not notarized by Apple. macOS refuses them when a browser "
              "downloaded the archive: fetch it with `curl -LO`, or run `xattr -dr com.apple.quarantine {name}`."),
    "windows-x86_64": System(
        "Windows on x86-64", "Windows 10 or later.",
        "clang++ (the default) or MSVC with `--cc msvc`. Both need the C++ workload of Visual Studio 2022 or of its Build Tools.",
        cache="`%LOCALAPPDATA%\\snakehead\\cache`", install="Unpack the archive where you like, and put its `bin` directory on the PATH. Keep the files together.", check="Get-FileHash {name}.zip",
        first="```\nExpand-Archive {name}.zip -DestinationPath .\n{name}\\bin\\snakehead.exe --version\n```\n\nThe executables are not signed: SmartScreen may ask before "
              "the first start."),
}

# of the repository's files, those in the archive, and of those not: the tests, the benchmarks, and the firmware for boards, which is built in the source tree
TREES = ("runtime", "stdlib", "cpython-compat")
LEFT_OUT = re.compile(r"runtime/(tests|bench|mcu)/")


def fail(why: str) -> None:
    sys.exit(f"dist.py: {why}")


def out_of(*argv: str) -> str:
    try:
        r = subprocess.run(argv, cwd=ROOT, stdout=subprocess.PIPE, encoding="utf-8")
    except OSError as e:
        sys.exit(f"dist.py: {argv[0]}: {e}")
    if r.returncode != 0:
        fail(f"{' '.join(argv)}: exit status {r.returncode}")
    return r.stdout.strip()


def system() -> str:
    os_name = {"linux": "linux", "darwin": "macos", "win32": "windows"}.get(sys.platform, sys.platform)
    cpu = {"amd64": "x86_64", "aarch64": "arm64"}.get(platform.machine().lower(), platform.machine().lower())
    name = f"{os_name}-{cpu}"
    if name not in SYSTEMS:
        fail(f"no archive is made for {name}: {', '.join(SYSTEMS)}")
    return name


def version_of(compiler: Path) -> str:
    """The version, which the executable and snakehead.opam must both name."""
    said = out_of(str(compiler), "--version").removeprefix("snakehead ")
    m = re.search(r'^version: "(.+)"$', (ROOT / "snakehead.opam").read_text(encoding="utf-8"), re.MULTILINE)
    if m is None or m.group(1) != said:
        fail(f"{compiler} is {said}, snakehead.opam is {m.group(1) if m else 'without a version'}: build the compiler again")
    return said


def vm(out: Path) -> Path:
    """shvm as a bundle is made of, with what a program that loads modules needs."""
    print("dist.py: building the register VM", file=sys.stderr, flush=True)
    return Path(out_of(sys.executable, "runtime/vm/build.py", "--ship", "--loading", "-o", str(out)).splitlines()[-1])


def standard_image(compiler: Path, out: Path) -> bytes:
    """The standard modules compiled for those that a program loads while it runs: a minute or two, once in each user's cache without it."""
    print("dist.py: compiling the standard modules", file=sys.stderr, flush=True)
    image = out / "standard.shbc"
    out_of(str(compiler.resolve()), "build", "--lib", "--vm", "<standard>", "-o", str(image))
    data = image.read_bytes()
    image.unlink()
    return data


def library(compiler: Path, out: Path) -> Files:
    """What the compiler made of the standard modules (library-checked) and their C++ for development builds (library-cpp), which each user's first
    checks and builds would make: some minutes on one processor."""
    print("dist.py: compiling the standard library", file=sys.stderr, flush=True)
    files: Files = {}
    with tempfile.TemporaryDirectory(dir=out) as tmp:
        for name, command in (("library-checked", "library-units"), ("library-cpp", "prebuild")):
            place = Path(tmp, name)
            out_of(str(compiler.resolve()), command, "-o", str(place))
            files |= {f"lib/{p.relative_to(tmp).as_posix()}": (p.read_bytes(), False) for p in sorted(place.rglob("*")) if p.is_file() and p.name != "used"}
    return files


def glibc_of(exe: Path) -> tuple[int, int]:
    """The newest glibc an executable asks for."""
    return max(((int(a), int(b)) for a, b in re.findall(r"\bGLIBC_(\d+)\.(\d+)", out_of("objdump", "-T", str(exe)))), default=(0, 0))


def notices(front: Front, windows: bool) -> str:
    kept = (ROOT / "runtime" / "native" / "hashlib_notice.inc").read_text(encoding="utf-8")   # (shvm has hashlib's C)
    hacl = kept[kept.index('R"notice(') + len('R"notice('):kept.rindex(')notice"')]
    texts = [(ROOT / "runtime" / "THIRD-PARTY-NOTICES.txt").read_text(encoding="utf-8"), hacl,
             *((TEXTS / n).read_text(encoding="utf-8") for n in (*front.notices, *(front.notices_windows if windows else ())))]
    return "\n".join(t.strip("\n") + "\n" for t in texts)


Files = dict[str, tuple[bytes, bool]]   # each path with its bytes and whether it is executable


def tar(out: IO[bytes], files: Files, when: int, prefix: str = "", links: dict[str, str] = {}) -> None:
    """A .tar.gz, the same for the same files."""
    with gzip.GzipFile("", "wb", 9, out, mtime=0) as packed, tarfile.open(fileobj=packed, mode="w", format=tarfile.GNU_FORMAT) as t:
        directories = {p.as_posix() for f in [*files, *links] for p in Path(f).parents} - {"."}
        for path in sorted([*directories, *files, *links]):
            info = tarfile.TarInfo(prefix + path)
            info.mtime, info.uname, info.gname = when, "root", "root"
            if path in directories:
                info.type, info.mode = tarfile.DIRTYPE, 0o755
                t.addfile(info)
            elif path in links:
                info.type, info.linkname = tarfile.SYMTYPE, links[path]
                t.addfile(info)
            else:
                data, runs = files[path]
                info.size, info.mode = len(data), 0o755 if runs else 0o644
                t.addfile(info, io.BytesIO(data))


def write(archive: Path, files: Files, when: int) -> None:
    if archive.suffix == ".zip":
        with zipfile.ZipFile(archive, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
            for path, (data, runs) in sorted(files.items()):
                # (a zip's times are local ones without a zone: a day earlier, so that they are in the future nowhere, where a build would never find its
                # objects newer than the runtime)
                entry = zipfile.ZipInfo(path, time.gmtime(when - 86400)[:6])
                entry.compress_type, entry.create_system, entry.external_attr = zipfile.ZIP_DEFLATED, 3, (0o100755 if runs else 0o100644) << 16
                z.writestr(entry, data)
        return
    with open(archive, "wb") as raw:
        tar(raw, files, when)


# -- the other forms: [tree] is what an archive has in its one directory --------------------------

HOME = "usr/lib/snakehead"      # where a .deb and an AppImage have it


def deb(out: Path, tree: Files, version: str, cpu: str, name: str, when: int) -> Path:
    """A Debian package: an ar archive of two tars, which needs no tool of Debian's to be made."""
    arch = {"x86_64": "amd64", "arm64": "arm64"}[cpu]
    files = {**{f"{HOME}/{p}": f for p, f in tree.items() if p not in ("LICENSE", "THIRD-PARTY-NOTICES.txt")},
             f"usr/share/doc/{name}/copyright": (b"Snakehead: https://github.com/aita/snakehead\n\n" + tree["LICENSE"][0] + b"\n" + tree["THIRD-PARTY-NOTICES.txt"][0], False)}
    links = {"usr/bin/snakehead": "../lib/snakehead/bin/snakehead", "usr/bin/shvm": "../lib/snakehead/bin/shvm"}
    other = "snakehead" if name != "snakehead" else "snakehead-vm"
    debian = version.replace("-", "~")     # (0.5.0-dev is before 0.5.0)
    # (Recommends: apt installs them unless told not to. The VM runs without; `build` and what is compiled to C++ need them)
    control = f"""Package: {name}
Version: {debian}
Architecture: {arch}
Maintainer: aita <aita@users.noreply.github.com>
Installed-Size: {sum(len(d) + 1023 for d, _ in files.values()) // 1024}
Depends: libc6 (>= {GLIBC[0]}.{GLIBC[1]})
Recommends: clang, lld
Suggests: g++ (>= 4:13), python3
Conflicts: {other}
Replaces: {other}
Section: devel
Priority: optional
Homepage: https://github.com/aita/snakehead
Description: compiler from Python to C++20, with a register VM
 Snakehead compiles Python, with or without type hints, to a native program,
 or runs it on its own virtual machine. It is experimental.
"""
    sums = "".join(f"{hashlib.md5(d).hexdigest()}  {p}\n" for p, (d, _) in sorted(files.items()))
    members = {"debian-binary": b"2.0\n"}
    for member, content, its_links in (("control.tar.gz", {"control": (control.encode(), False), "md5sums": (sums.encode(), False)}, {}), ("data.tar.gz", files, links)):
        packed = io.BytesIO()
        tar(packed, content, when, "./", its_links)
        members[member] = packed.getvalue()
    path = out / f"{name}_{debian}_{arch}.deb"
    path.write_bytes(b"!<arch>\n" + b"".join(
        f"{m:<16}{when:<12}{0:<6}{0:<6}{'100644':<8}{len(d):<10}`\n".encode() + d + b"\n" * (len(d) % 2) for m, d in members.items()))
    return path


# (each start of an AppImage is at another place, and what is built from the runtime's headers is kept by their place: so the first
# start puts the release into the user's cache, whole or not at all, and runs it from there. Without a cache it runs where it is)
APPRUN = """#!/bin/sh
# SPDX-License-Identifier: MIT
root="$APPDIR/usr/lib/snakehead"
cache="${{SNAKEHEAD_CACHE_DIR:-${{XDG_CACHE_HOME:-$HOME/.cache}}/snakehead}}/appimage"
kept="$cache/{identity}"
if [ ! -x "$kept/bin/snakehead" ]; then
    {{ mkdir -p "$cache" && cp -Rp "$root" "$kept.$$" && mv "$kept.$$" "$kept"; }} 2> /dev/null || rm -rf "$kept.$$" 2> /dev/null
fi
[ ! -x "$kept/bin/snakehead" ] || root="$kept"
exec "$root/bin/snakehead" "$@"
"""


def appimage_runtime(cpu: str) -> bytes:
    """What an AppImage begins with: the release and the digest are compiler/ocaml/src/driver/pack.ml's, for a program's."""
    pack = (ROOT / "compiler" / "ocaml" / "src" / "driver" / "pack.ml").read_text(encoding="utf-8")
    release = re.findall(r'runtime_release = "(\d+)"', pack)[0]
    want = re.findall(rf'"{cpu}", "([0-9a-f]{{64}})"', pack)[0]
    file = Path(os.environ.get("SNAKEHEAD_APPIMAGE_RUNTIME") or ROOT / "build" / "appimage" / release / f"runtime-{cpu}")
    if not file.exists():
        file.parent.mkdir(parents=True, exist_ok=True)
        out_of("curl", "--fail", "--silent", "--show-error", "--location", "--retry", "3", "--output", str(file) + ".part",
               f"https://github.com/AppImage/type2-runtime/releases/download/{release}/runtime-{cpu}")
        os.replace(str(file) + ".part", file)
    if sha256(file) != want:
        fail(f"{file} is not AppImage's runtime-{cpu} of the release {release}: its SHA-256 is another")
    return file.read_bytes()


def lay(directory: Path, files: Files) -> None:
    for path, (data, runs) in files.items():
        file = directory / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_bytes(data)
        file.chmod(0o755 if runs else 0o644)


def appimage(out: Path, tree: Files, version: str, cpu: str, name: str, when: int) -> Path:
    arch = {"x86_64": "x86_64", "arm64": "aarch64"}[cpu]
    front = appimage_runtime(arch)
    tree = dict(tree)
    tree["THIRD-PARTY-NOTICES.txt"] = (tree["THIRD-PARTY-NOTICES.txt"][0] + b"\n" + (ROOT / "runtime" / "pack" / "APPIMAGE-NOTICES.txt").read_bytes(), False)
    identity = f"{name}-{version}-" + hashlib.sha256(b"".join(p.encode() + b"\0" + hashlib.sha256(d).digest() for p, (d, _) in sorted(tree.items()))).hexdigest()[:16]
    entry = "[Desktop Entry]\nType=Application\nName=Snakehead\nComment=Compiler from Python to C++\nExec=snakehead repl\nIcon=snakehead\nTerminal=true\nCategories=Development;\n"
    path = out / f"{name}-{version}-{arch}.AppImage"
    with tempfile.TemporaryDirectory(dir=out) as tmp:
        lay(Path(tmp, "AppDir"), {**{f"{HOME}/{p}": f for p, f in tree.items()}, "AppRun": (APPRUN.format(identity=identity).encode(), True), "snakehead.desktop": (entry.encode(), False),
                                  "snakehead.svg": ((TEXTS / "icon.svg").read_bytes(), False)})
        squashfs = Path(tmp, "squashfs")
        env = {k: v for k, v in os.environ.items() if k != "SOURCE_DATE_EPOCH"}
        try:
            r = subprocess.run(["mksquashfs", str(Path(tmp, "AppDir")), str(squashfs), "-root-owned", "-noappend", "-comp", "zstd", "-all-time", str(when), "-mkfs-time", str(when), "-no-progress"],
                               env=env, stdout=subprocess.DEVNULL)
        except OSError as e:
            sys.exit(f"dist.py: mksquashfs: {e} (the package squashfs-tools)")
        if r.returncode != 0:
            fail(f"mksquashfs: exit status {r.returncode}")
        path.write_bytes(front + squashfs.read_bytes())
    path.chmod(0o755)
    return path


def app_files(tree: Files, version: str) -> Files:
    """Snakehead.app: opened, it starts a Terminal in which snakehead is on the PATH."""
    plist = {"CFBundleName": "Snakehead", "CFBundleDisplayName": "Snakehead", "CFBundleIdentifier": "io.github.aita.snakehead", "CFBundleExecutable": "Snakehead",
             "CFBundlePackageType": "APPL", "CFBundleInfoDictionaryVersion": "6.0", "CFBundleShortVersionString": version.partition("-")[0], "CFBundleVersion": version.partition("-")[0],
             "LSMinimumSystemVersion": MACOS, "LSApplicationCategoryType": "public.app-category.developer-tools"}
    c = "Snakehead.app/Contents"
    return {f"{c}/Info.plist": (plistlib.dumps(plist), False), f"{c}/PkgInfo": (b"APPL????", False), f"{c}/MacOS/Snakehead": ((TEXTS / "app-open.sh").read_bytes(), True),
            f"{c}/Resources/Snakehead.command": ((TEXTS / "app-terminal.sh").read_bytes(), True), **{f"{c}/Resources/snakehead/{p}": f for p, f in tree.items()}}


def signed(files: Files, code: list[str], app: str = "") -> Files:
    """[files] with the executables [code] signed, then the bundle [app] around them: with the certificate that SNAKEHEAD_CODESIGN_IDENTITY names, for
    a notarization, else ad hoc, which arm64 needs to start them."""
    identity = os.environ.get("SNAKEHEAD_CODESIGN_IDENTITY") or "-"
    how = ["codesign", "--force", "--sign", identity, *(["--options", "runtime", "--timestamp"] if identity != "-" else [])]
    with tempfile.TemporaryDirectory() as tmp:
        lay(Path(tmp), files)
        for file in code:
            out_of(*how, "--entitlements", str(TEXTS / "entitlements.plist"), str(Path(tmp, file)))
        if app:
            out_of(*how, str(Path(tmp, app)))
        return {p.relative_to(tmp).as_posix(): (p.read_bytes(), os.access(p, os.X_OK)) for p in Path(tmp).rglob("*") if p.is_file()}


def sha256(file: Path) -> str:
    return hashlib.sha256(file.read_bytes()).hexdigest()


def sums(directory: Path) -> int:
    lines = []
    for said in sorted(directory.glob("*.sha256")):
        line = f"{sha256(said.with_suffix(''))}  {said.stem}\n"
        if said.read_text(encoding="utf-8") != line:
            fail(f"{said.stem} is not the file that its .sha256 was made of")
        lines.append(line)
    if not lines:
        fail(f"no file with a .sha256 in {directory}")
    (directory / "SHA256SUMS").write_text("".join(lines), encoding="utf-8", newline="\n")
    print(directory / "SHA256SUMS")
    return 0


def tree_of(front: Front, compiler: Path, shvm: Path, image: bytes, made: Files, target: str, about: dict[str, str]) -> Files:
    """What the archive has in its directory, but for README.md."""
    executables: Files = {}
    for name, exe, strip in (("snakehead", compiler, not front.on_vm), ("shvm", shvm, True)):
        data = exe.read_bytes()
        if target.startswith("linux"):
            with tempfile.TemporaryDirectory() as tmp:
                copy = Path(tmp, name)
                shutil.copyfile(exe, copy)
                copy.chmod(0o755)
                if strip:   # (without its symbols: a third of the size)
                    out_of("strip", str(copy))
                asks, data = glibc_of(copy), copy.read_bytes()
            if asks > GLIBC:
                fail(f"{exe} asks for glibc {asks[0]}.{asks[1]}: README.md says {GLIBC[0]}.{GLIBC[1]} (build on the older system, or change GLIBC)")
        executables[f"bin/{name}{EXE}"] = (data, True)
    # (snakehead-release.txt: the mark by which the compiler knows that it is a release, place_of_compiler.ml)
    texts = {"LICENSE": (ROOT / "LICENSE").read_text(encoding="utf-8"), "THIRD-PARTY-NOTICES.txt": notices(front, target.startswith("windows")),
             "snakehead-release.txt": "".join(f"{k} {v}\n" for k, v in about.items())}
    files: Files = {"lib/standard.shbc": (image, False), **made, **executables, **{p: (t.encode(), False) for p, t in texts.items()}}
    for path in out_of("git", "ls-files", "-z", *TREES).split("\0"):
        if path and not LEFT_OUT.match(path):
            files[path] = ((ROOT / path).read_bytes(), False)
    return files


def readme(target: str, name: str, version: str, form: str) -> tuple[bytes, bool]:
    s = SYSTEMS[target]
    install, first = s.install, s.first
    if form == "deb":
        install, first = "`sudo apt install ./FILE.deb` puts `snakehead` and `shvm` on the PATH. Its files are in `/usr/lib/snakehead`.", ""
    elif form == "appimage":
        install, first = ("The AppImage is one file: make it executable (`chmod +x`), and call it `snakehead` in a directory on the PATH. The first start puts its files into "
                          "`~/.cache/snakehead/appimage`, some 120 MB, and runs them from there; a directory there of an older version can be deleted. Without FUSE, "
                          "set `APPIMAGE_EXTRACT_AND_RUN=1`.", "")
    elif form == "app":
        install, first = ("Move `Snakehead.app` into Applications. Opening it starts a Terminal in which `snakehead` is on the PATH, and says how to have it in every one.",
                          first.partition("\n\n")[2].replace("{name}", "/Applications/Snakehead.app"))
    fields = {"version": version, "system": s.title, "needs": s.needs, "cxx": s.cxx, "cache": s.cache, "install": install, "check": s.check.format(name=name), "first": first.format(name=name)}
    return re.sub(r"\{(\w+)\}", lambda m: fields[m.group(1)], (TEXTS / "README.md").read_text(encoding="utf-8")).encode(), False


def main() -> int:
    if sys.argv[1:2] == ["sums"] and len(sys.argv) == 3:
        return sums(Path(sys.argv[2]))
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("-o", "--out", type=Path, default=ROOT / "build" / "dist", metavar="DIR")
    ap.add_argument("--format", action="append", choices=("archive", "deb", "appimage", "app"), help="what to make (default: all that the system has)")
    ap.add_argument("--front", action="append", choices=sorted(FRONTS), help="the compiler to pack (default: what a release has on this system, RELEASED)")
    ap.add_argument("--build", action="store_true", help="build that compiler first, where it is built already too")
    ap.add_argument("--compiler", type=Path, metavar="EXE", help="its executable, where it is not where its build puts it (with one --front)")
    ap.add_argument("--shvm", type=Path, metavar="EXE", help="the VM, built already (runtime/vm/build.py --ship --loading)")
    a = ap.parse_args()
    target = system()
    os_name, _, cpu = target.partition("-")
    has = {"linux": ("archive", "deb", "appimage"), "macos": ("archive", "app"), "windows": ("archive",)}[os_name]
    formats = a.format or has
    if set(formats) - set(has):
        ap.error(f"{target} has {', '.join(has)}")
    fronts = a.front or list(RELEASED[os_name])
    if a.compiler and len(fronts) != 1:
        ap.error("--compiler is the executable of one --front")
    out: Path = a.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    commit = out_of("git", "rev-parse", "HEAD") + ("-changed" if out_of("git", "status", "--porcelain", "--untracked-files=no") else "")
    when = int(out_of("git", "log", "-1", "--format=%ct"))
    compilers = {}
    for front in fronts:
        compilers[front] = a.compiler or ROOT / FRONTS[front].exe
        for command in FRONTS[front].build if a.build or not compilers[front].is_file() else ():
            print(f"dist.py: {' '.join(command)}", file=sys.stderr, flush=True)
            if subprocess.run([sys.executable if c == "python" else c for c in command], cwd=ROOT, stdout=sys.stderr).returncode != 0:
                fail(f"{' '.join(command)} failed")
        if not compilers[front].is_file():
            fail(f"{compilers[front]} is not there")
    version = {version_of(c) for c in compilers.values()}.pop()   # (each is snakehead.opam's)
    # (both take their minute, the VM on every processor and the other on one)
    with ThreadPoolExecutor(2) as pool:
        made = pool.submit(standard_image, compilers[fronts[0]], out)
        shvm = a.shvm or vm(ROOT / "build" / "vm-dist")
        image = made.result()

    for front in fronts:
        name = "snakehead-vm" if FRONTS[front].on_vm else "snakehead"
        full = f"{name}-{version}-{target}"
        tree = tree_of(FRONTS[front], compilers[front], shvm, image, library(compilers[front], out), target,
                       {"version": version, "system": target, "commit": commit, "front": front, "form": "bytecode" if FRONTS[front].on_vm else "native"})
        if os_name == "macos":
            tree = signed(tree, ["bin/snakehead", "bin/shvm"])
        for form in formats:
            files = {**tree, "README.md": readme(target, full, version, form)}
            if form == "archive":
                path = out / (full + (".zip" if os_name == "windows" else ".tar.gz"))
                write(path, {f"{full}/{p}": f for p, f in files.items()}, when)
            elif form == "deb":
                path = deb(out, files, version, cpu, name, when)
            elif form == "appimage":
                path = appimage(out, files, version, cpu, name, when)
            else:
                path = out / f"{full}.app.zip"
                write(path, signed(app_files(files, version), [], "Snakehead.app"), when)
            path.with_name(path.name + ".sha256").write_text(f"{sha256(path)}  {path.name}\n", encoding="utf-8", newline="\n")
            print(path)
    return 0


if __name__ == "__main__":
    sys.exit(main())
