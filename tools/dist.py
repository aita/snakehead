# SPDX-License-Identifier: MIT
"""The archive of a release for this system: the compiler, the register VM, the runtime, the standard modules and the licences
(docs/releases.md, "The archives").

    python tools/dist.py [-o DIR] [--front NAME] [--build] [--compiler EXE] [--shvm EXE]
    python tools/dist.py sums DIR       # DIR/SHA256SUMS, of the archives in DIR, each checked against its .sha256

writes DIR/snakehead-VERSION-SYSTEM.tar.gz (.zip for Windows) and its .sha256, and prints the archive's path; DIR is build/dist.
It is built for the machine it runs on. The same commit gives the same archive, where the executables are the same.
tests/dist_test.py tries an archive.

FRONTS has the compilers that can be packed. An entry says how it is built, where its executable is and whose licences that
has. All that the archive asks of one: it is one executable, prints "snakehead VERSION" for --version, and finds runtime/ and
stdlib/ upward from itself (compiler/ocaml/src/semantic/place_of_compiler.ml).
"""
from __future__ import annotations

import argparse
import gzip
import hashlib
import io
import os
import platform
import re
import shutil
import subprocess
import sys
import tarfile
import time
import zipfile
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TEXTS = ROOT / "tools" / "release"
EXE = ".exe" if os.name == "nt" else ""


@dataclass(frozen=True)
class Front:
    build: tuple[tuple[str, ...], ...]     # the commands that make it, in the repository's root
    exe: str
    notices: tuple[str, ...]               # in tools/release: of what is linked into it
    notices_windows: tuple[str, ...] = ()  # and there also


FRONTS = {
    "ocaml": Front((("dune", "build", "compiler/ocaml/src/cli/main.exe"),), "_build/default/compiler/ocaml/src/cli/main.exe",
                   ("NOTICES-OCAML.txt",), ("NOTICES-OCAML-WINDOWS.txt",)),
}
FRONT = "ocaml"   # the one that is released


@dataclass(frozen=True)
class System:
    """What an archive's README.md says of its system."""
    title: str
    needs: str
    cxx: str
    cache: str = "`~/.cache/snakehead`"
    link: str = ", or link `bin/snakehead` into a directory that is"
    check: str = "sha256sum --check --ignore-missing SHA256SUMS"
    first: str = "```\ntar -xzf {name}.tar.gz\n{name}/bin/snakehead --version\n```"


GLIBC = (2, 38)   # the oldest C library an archive for Linux runs with: a build that asks for a later one fails here
LINUX = "clang++ (the default; with lld a release build is optimised across modules), or GCC 13 or later with `--cc gcc`."
SYSTEMS = {
    "linux-x86_64": System("Linux on x86-64", f"glibc {GLIBC[0]}.{GLIBC[1]} or later (Ubuntu 24.04, Debian 13, Fedora 39, RHEL 10 and later).", LINUX),
    "linux-arm64": System("Linux on arm64", f"glibc {GLIBC[0]}.{GLIBC[1]} or later (Ubuntu 24.04, Debian 13, Fedora 39, RHEL 10 and later).", LINUX),
    "macos-arm64": System(
        "macOS on Apple silicon", "macOS 15 or later.", "clang++ of Xcode's command line tools (`xcode-select --install`).",
        check="shasum -a 256 --check --ignore-missing SHA256SUMS",
        first="```\ntar -xzf {name}.tar.gz\n{name}/bin/snakehead --version\n```\n\nThe executables are not notarized by Apple. macOS refuses them when a browser "
              "downloaded the archive: fetch it with `curl -LO`, or run `xattr -dr com.apple.quarantine {name}`."),
    "windows-x86_64": System(
        "Windows on x86-64", "Windows 10 or later.",
        "clang++ (the default) or MSVC with `--cc msvc`. Both need the C++ workload of Visual Studio 2022 or of its Build Tools.",
        cache="`%LOCALAPPDATA%\\snakehead\\cache`", link="", check="Get-FileHash {name}.zip",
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
    out_of(str(compiler.resolve()), "vm", "--module", "<standard>", "-o", str(image))
    data = image.read_bytes()
    image.unlink()
    return data


def glibc_of(exe: Path) -> tuple[int, int]:
    """The newest glibc an executable asks for."""
    return max(((int(a), int(b)) for a, b in re.findall(r"\bGLIBC_(\d+)\.(\d+)", out_of("objdump", "-T", str(exe)))), default=(0, 0))


def notices(front: Front, windows: bool) -> str:
    kept = (ROOT / "runtime" / "native" / "hashlib_notice.inc").read_text(encoding="utf-8")   # (shvm has hashlib's C)
    hacl = kept[kept.index('R"notice(') + len('R"notice('):kept.rindex(')notice"')]
    texts = [(ROOT / "runtime" / "THIRD-PARTY-NOTICES.txt").read_text(encoding="utf-8"), hacl,
             *((TEXTS / n).read_text(encoding="utf-8") for n in (*front.notices, *(front.notices_windows if windows else ())))]
    return "\n".join(t.strip("\n") + "\n" for t in texts)


def write(archive: Path, files: dict[str, tuple[bytes, bool]], when: int) -> None:
    """[files]: each path with its bytes and whether it is executable; the same files give the same bytes."""
    if archive.suffix == ".zip":
        with zipfile.ZipFile(archive, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
            for path, (data, runs) in sorted(files.items()):
                # (a zip's times are local ones without a zone: a day earlier, so that they are in the future nowhere, where a build would never find its
                # objects newer than the runtime)
                entry = zipfile.ZipInfo(path, time.gmtime(when - 86400)[:6])
                entry.compress_type, entry.create_system, entry.external_attr = zipfile.ZIP_DEFLATED, 3, (0o100755 if runs else 0o100644) << 16
                z.writestr(entry, data)
        return
    with open(archive, "wb") as raw, gzip.GzipFile("", "wb", 9, raw, mtime=0) as packed, tarfile.open(fileobj=packed, mode="w", format=tarfile.PAX_FORMAT) as t:
        directories = {str(p.as_posix()) for f in files for p in Path(f).parents} - {"."}
        for path in sorted([*directories, *files]):
            info = tarfile.TarInfo(path)
            info.mtime = when
            if path in directories:
                info.type, info.mode = tarfile.DIRTYPE, 0o755
                t.addfile(info)
            else:
                data, runs = files[path]
                info.size, info.mode = len(data), 0o755 if runs else 0o644
                t.addfile(info, io.BytesIO(data))


def sha256(file: Path) -> str:
    return hashlib.sha256(file.read_bytes()).hexdigest()


def sums(directory: Path) -> int:
    lines = []
    for archive in sorted([*directory.glob("snakehead-*.tar.gz"), *directory.glob("snakehead-*.zip")]):
        line = f"{sha256(archive)}  {archive.name}\n"
        if archive.with_name(archive.name + ".sha256").read_text(encoding="utf-8") != line:
            fail(f"{archive} is not the file that its .sha256 was made of")
        lines.append(line)
    if not lines:
        fail(f"no archive in {directory}")
    (directory / "SHA256SUMS").write_text("".join(lines), encoding="utf-8", newline="\n")
    print(directory / "SHA256SUMS")
    return 0


def main() -> int:
    if sys.argv[1:2] == ["sums"] and len(sys.argv) == 3:
        return sums(Path(sys.argv[2]))
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("-o", "--out", type=Path, default=ROOT / "build" / "dist", metavar="DIR")
    ap.add_argument("--front", choices=sorted(FRONTS), default=FRONT, help=f"the compiler to pack (default: {FRONT})")
    ap.add_argument("--build", action="store_true", help="build that compiler first")
    ap.add_argument("--compiler", type=Path, metavar="EXE", help="its executable, where it is not where its build puts it")
    ap.add_argument("--shvm", type=Path, metavar="EXE", help="the VM, built already (runtime/vm/build.py --ship --loading)")
    a = ap.parse_args()
    front, target = FRONTS[a.front], system()
    linux, windows = target.startswith("linux"), target.startswith("windows")
    for command in front.build if a.build else ():
        print(f"dist.py: {' '.join(command)}", file=sys.stderr, flush=True)
        if subprocess.run(command, cwd=ROOT, stdout=sys.stderr).returncode != 0:
            fail(f"{' '.join(command)} failed")
    compiler = a.compiler or ROOT / front.exe
    if not compiler.is_file():
        fail(f"{compiler} is not there: --build builds it")
    version = version_of(compiler)
    commit = out_of("git", "rev-parse", "HEAD") + ("-changed" if out_of("git", "status", "--porcelain", "--untracked-files=no") else "")
    when = int(out_of("git", "log", "-1", "--format=%ct"))
    out: Path = a.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    # (both take their minute, the VM on every processor and the other on one)
    with ThreadPoolExecutor(2) as pool:
        made = pool.submit(standard_image, compiler, out)
        shvm = a.shvm or vm(ROOT / "build" / "vm-dist")
        image = made.result()

    executables = {}
    for name, exe in (("snakehead", compiler), ("shvm", shvm)):
        if linux:   # (without its symbols: a third of the size)
            stripped = out / f"{name}.stripped"
            shutil.copyfile(exe, stripped)
            stripped.chmod(0o755)
            out_of("strip", str(stripped))
            asks = glibc_of(stripped)
            if asks > GLIBC:
                fail(f"{exe} asks for glibc {asks[0]}.{asks[1]}: README.md says {GLIBC[0]}.{GLIBC[1]} (build on the older system, or change GLIBC)")
            executables[f"bin/{name}"] = stripped.read_bytes()
            stripped.unlink()
        else:
            executables[f"bin/{name}{EXE}"] = exe.read_bytes()

    name, about = f"snakehead-{version}-{target}", SYSTEMS[target]
    fields = {"version": version, "system": about.title, "needs": about.needs, "cxx": about.cxx, "cache": about.cache, "link": about.link,
              "check": about.check.format(name=name), "first": about.first.format(name=name)}
    readme = re.sub(r"\{(\w+)\}", lambda m: fields[m.group(1)], (TEXTS / "README.md").read_text(encoding="utf-8"))
    texts = {"README.md": readme, "LICENSE": (ROOT / "LICENSE").read_text(encoding="utf-8"), "THIRD-PARTY-NOTICES.txt": notices(front, windows),
             # (the mark by which the compiler knows that it is a release: vm_cmd.ml)
             "snakehead-release.txt": f"version {version}\nsystem {target}\ncommit {commit}\nfront {a.front}\n"}
    files = {"lib/standard.shbc": (image, False), **{p: (d, True) for p, d in executables.items()}, **{p: (t.encode(), False) for p, t in texts.items()}}
    for path in out_of("git", "ls-files", "-z", *TREES).split("\0"):
        if path and not LEFT_OUT.match(path):
            files[path] = ((ROOT / path).read_bytes(), False)
    archive = out / (name + (".zip" if windows else ".tar.gz"))
    write(archive, {f"{name}/{p}": f for p, f in files.items()}, when)
    archive.with_name(archive.name + ".sha256").write_text(f"{sha256(archive)}  {archive.name}\n", encoding="utf-8", newline="\n")
    print(archive)
    return 0


if __name__ == "__main__":
    sys.exit(main())
