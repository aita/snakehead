"""Build and run snakehead::Class's C++ tests (``snakehead/runtime/tests/class``): one executable of the
tests on the header alone (``runtime/include/snakehead/class/class.hpp``) and the standard library.

They are built with the compiler setuptools finds (MSVC on Windows, the C++ driver elsewhere;
``CXX`` picks it), with the library's flags (C++20, no exceptions, no RTTI)::

    python runtime/tests/class/build.py                 # from snakehead/: build and run them
    python runtime/tests/class/build.py --sanitize      # under AddressSanitizer and UBSan (gcc/clang)
    python runtime/tests/class/build.py -- some_test    # only the named tests

The engine's Python suite runs this file too (the engine's test_core_cpp.py).
"""
from __future__ import annotations

import argparse
import contextlib
import os
import shutil
import subprocess
import sys
from pathlib import Path

from setuptools._distutils.ccompiler import new_compiler
from setuptools._distutils.sysconfig import customize_compiler

TESTS = Path(__file__).resolve().parent
RUNTIME = TESTS.parent.parent
SNAKEHEAD = RUNTIME.parent


def sources() -> list[Path]:
    """The tests, in a fixed order."""
    return sorted(TESTS.glob("*.cpp"))


def _put_vswhere_on_path() -> None:
    """Put the Visual Studio Installer directory on PATH: without vswhere.exe, setuptools
    fails to find MSVC on a non-English Windows."""
    if shutil.which("vswhere"):
        return
    root = os.environ.get("ProgramFiles(x86)") or os.environ.get("ProgramFiles")
    installer = os.path.join(root or "", "Microsoft Visual Studio", "Installer")
    if os.path.isfile(os.path.join(installer, "vswhere.exe")):
        os.environ["PATH"] = installer + os.pathsep + os.environ.get("PATH", "")


def build(out_dir: Path, *, sanitize: bool = False) -> Path:
    """Compile the tests into ``out_dir``; returns the executable's path. Raises setuptools'
    CompileError or LinkError (with the compiler's output printed)."""
    if sys.platform == "win32":
        _put_vswhere_on_path()
    cc = new_compiler()
    customize_compiler(cc)
    if cc.compiler_type == "msvc":
        if sanitize:
            raise SystemExit("--sanitize needs gcc or clang (run it in WSL or on Linux)")
        args = ["/std:c++20", "/GR-", "/utf-8", "/W4", "/Od"]
        link_args: list[str] = []
    else:
        args = ["-std=c++20", "-fno-exceptions", "-fno-rtti", "-Wall", "-Wextra", "-O1", "-g"]
        link_args = []
        if sanitize:
            flags = ["-fsanitize=address,undefined", "-fno-omit-frame-pointer", "-fno-sanitize-recover=undefined"]
            args += flags
            link_args += flags
    out_dir = out_dir.resolve()
    out_dir.mkdir(parents=True, exist_ok=True)
    # (compiled from tests/class/ by relative paths, as tests/gc/build.py does, to keep the
    # objects' paths short)
    with contextlib.chdir(TESTS):
        objects = cc.compile([str(p.relative_to(TESTS)) for p in sources()], output_dir=str(out_dir / "obj"),
                             include_dirs=[str(RUNTIME / "include")], extra_postargs=args)
    name = "class_tests"
    cc.link_executable(objects, name, output_dir=str(out_dir), extra_postargs=link_args, target_lang="c++")
    exe = out_dir / (name + ".exe" if sys.platform == "win32" else name)
    if not exe.exists():
        raise FileNotFoundError(exe)
    return exe


def run(exe: Path, names: list[str] | None = None) -> subprocess.CompletedProcess[str]:
    """Run the tests (every one, or the named ones), capturing their output."""
    return subprocess.run([str(exe), *(names or [])], capture_output=True, text=True, timeout=600, check=False)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--sanitize", action="store_true", help="build with AddressSanitizer and UBSan (gcc or clang)")
    parser.add_argument("--out", type=Path, default=SNAKEHEAD / "build" / "class_tests",
                        help="where to build (default: snakehead/build/class_tests)")
    parser.add_argument("names", nargs="*", help="run only these tests")
    ns = parser.parse_args()
    exe = build(ns.out / ("sanitized" if ns.sanitize else "plain"), sanitize=ns.sanitize)
    result = run(exe, ns.names)
    sys.stdout.write(result.stdout)
    sys.stderr.write(result.stderr)
    return result.returncode


if __name__ == "__main__":
    raise SystemExit(main())
