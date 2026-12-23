# SPDX-License-Identifier: MIT
"""Puts SDL 3 into sdl3/ beside this file, where sdl_build.py and snakehead.build look (CPython).

    python get_sdl.py

On Windows it downloads SDL's own build (x64) and checks its hash. On Linux and macOS it builds
the release's source with git, CMake and a C compiler; on Linux SDL also needs the headers of
the window system (README.md lists the packages), else it builds without windows.
"""

import hashlib
import io
import platform
import shutil
import subprocess
import sys
import tempfile
import urllib.request
import zipfile
from pathlib import Path

VERSION = "3.4.22"
SHA256 = "8e2abf2c6a0d91593b1cc9af6da5368f916da7fc8defae1bb1921247ba30954b"  # of the zip
SITE = "https://github.com/libsdl-org/SDL"
HERE = Path(__file__).resolve().parent


def download(to: Path) -> None:
    url = f"{SITE}/releases/download/release-{VERSION}/SDL3-devel-{VERSION}-VC.zip"
    print("downloading", url)
    with urllib.request.urlopen(url) as answer:
        data = answer.read()
    if hashlib.sha256(data).hexdigest() != SHA256:
        sys.exit(f"{url} is not the file this script was written for")
    with tempfile.TemporaryDirectory() as scratch:
        zipfile.ZipFile(io.BytesIO(data)).extractall(scratch)
        top = Path(scratch) / f"SDL3-{VERSION}"
        shutil.copytree(top / "include", to / "include")
        for name, folder in [("SDL3.dll", "bin"), ("SDL3.lib", "lib")]:
            (to / folder).mkdir()
            shutil.copy(top / "lib" / "x64" / name, to / folder / name)
        shutil.copy(top / "LICENSE.txt", to / "LICENSE.txt")


def build(to: Path) -> None:
    with tempfile.TemporaryDirectory() as scratch:
        source, objects = f"{scratch}/SDL", f"{scratch}/build"
        for command in [
            ["git", "clone", "--depth", "1", "--branch", f"release-{VERSION}", SITE, source],
            ["cmake", "-S", source, "-B", objects, "-DCMAKE_BUILD_TYPE=Release",
             f"-DCMAKE_INSTALL_PREFIX={to}", "-DCMAKE_INSTALL_LIBDIR=lib", "-DSDL_TEST_LIBRARY=OFF"],
            ["cmake", "--build", objects, "--parallel"],
            ["cmake", "--install", objects],
        ]:  # fmt: skip
            print(" ".join(command))
            subprocess.run(command, check=True)


def main() -> None:
    to = HERE / "sdl3"
    if to.exists():
        sys.exit(f"{to} is there already; delete it to fetch SDL again")
    if platform.system() == "Windows":
        download(to)
    else:
        build(to)
    print(f"SDL {VERSION} is in {to}")


if __name__ == "__main__":
    main()
