# SPDX-License-Identifier: MIT
"""Build and run the collector's C++ tests (``snakehead/runtime/tests/gc``): one executable of the
collector's source (``snakehead/runtime/src/gc/gc.cpp``, with its debug checks and its mutants on), the
runner (``main.cpp``, ``check.hpp``) and the tests, on the standard library alone.

They are built with the compiler setuptools finds (MSVC on Windows, the C++ driver elsewhere;
``CXX`` picks it), with the collector's flags (C++20, no exceptions, no RTTI)::

    python runtime/tests/gc/build.py                 # from snakehead/: build and run them
    python runtime/tests/gc/build.py --sanitize      # under AddressSanitizer and UBSan (gcc/clang)
    python runtime/tests/gc/build.py --tsan          # under ThreadSanitizer (gcc/clang)
    python runtime/tests/gc/build.py -- some_test    # only the named tests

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
    """The collector's source and the tests, in a fixed order."""
    return [RUNTIME / "src" / "gc" / "gc.cpp", *sorted(TESTS.glob("*.cpp"))]


def _put_vswhere_on_path() -> None:
    """Put the Visual Studio Installer directory on PATH: without vswhere.exe, setuptools
    fails to find MSVC on a non-English Windows."""
    if shutil.which("vswhere"):
        return
    root = os.environ.get("ProgramFiles(x86)") or os.environ.get("ProgramFiles")
    installer = os.path.join(root or "", "Microsoft Visual Studio", "Installer")
    if os.path.isfile(os.path.join(installer, "vswhere.exe")):
        os.environ["PATH"] = installer + os.pathsep + os.environ.get("PATH", "")


def build(out_dir: Path, *, sanitize: bool = False, tsan: bool = False) -> Path:
    """Compile the runner into ``out_dir``; returns the executable's path. Raises setuptools'
    CompileError or LinkError (with the compiler's output printed)."""
    if sys.platform == "win32":
        _put_vswhere_on_path()
    cc = new_compiler()
    customize_compiler(cc)
    defines = ["SNAKEHEAD_GC_DEBUG", "SNAKEHEAD_GC_MUTANTS", "SNAKEHEAD_GC_CONSERVATIVE"]
    if cc.compiler_type == "msvc":
        if sanitize or tsan:
            raise SystemExit("--sanitize and --tsan need gcc or clang (run them in WSL or on Linux)")
        args = ["/std:c++20", "/GR-", "/utf-8", "/W4", "/Od", *(f"/D{d}" for d in defines)]
        link_args: list[str] = []
    else:
        args = ["-std=c++20", "-fno-exceptions", "-fno-rtti", "-ffp-contract=off",
                "-Wall", "-Wextra", "-O1", "-g", "-pthread", *(f"-D{d}" for d in defines)]
        link_args = ["-pthread"]  # (test_gc_heaps.cpp runs a heap per thread)
        for on, flags in ((sanitize, ["-fsanitize=address,undefined", "-fno-omit-frame-pointer",
                                      "-fno-sanitize-recover=undefined"]),
                          (tsan, ["-fsanitize=thread", "-fno-omit-frame-pointer"])):
            if on:
                args += flags
                link_args += flags
    out_dir = out_dir.resolve()
    out_dir.mkdir(parents=True, exist_ok=True)
    # (compiled from runtime/ by relative paths: the objects go to obj/src/gc/, obj/tests/gc/, not
    # under each source's whole path, which can pass Windows' path limit in a deep checkout)
    with contextlib.chdir(RUNTIME):
        objects = cc.compile([str(p.relative_to(RUNTIME)) for p in sources()], output_dir=str(out_dir / "obj"),
                             include_dirs=[str(TESTS), str(RUNTIME / "include")], extra_postargs=args)
    name = "gc_tests"
    cc.link_executable(objects, name, output_dir=str(out_dir), extra_postargs=link_args, target_lang="c++")
    exe = out_dir / (name + ".exe" if sys.platform == "win32" else name)
    if not exe.exists():
        raise FileNotFoundError(exe)
    return exe


def run(exe: Path, names: list[str] | None = None) -> subprocess.CompletedProcess[str]:
    """Run the runner (every test, or the named ones), capturing its output."""
    env = dict(os.environ)
    env.setdefault("ASAN_OPTIONS", "detect_leaks=1:abort_on_error=0")
    return subprocess.run([str(exe), *(names or [])], capture_output=True, text=True,
                          env=env, timeout=1200, check=False)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--sanitize", action="store_true", help="build with AddressSanitizer and UBSan (gcc or clang)")
    parser.add_argument("--tsan", action="store_true", help="build with ThreadSanitizer (gcc or clang)")
    parser.add_argument("--out", type=Path, default=SNAKEHEAD / "build" / "gc_tests",
                        help="where to build (default: snakehead/build/gc_tests)")
    parser.add_argument("--seeds", type=int, help="run the random test alone (test_gc_random.cpp), over so many seeds")
    parser.add_argument("--steps", type=int, help="with --seeds: the steps of each (default: 6000)")
    parser.add_argument("--first", type=int, help="with --seeds: the first (default: 1)")
    parser.add_argument("names", nargs="*", help="run only these tests")
    ns = parser.parse_args()
    if ns.seeds is not None:
        ns.names = ["gc_random_marking_against_a_walk"]
        for name in ("seeds", "steps", "first"):
            if (value := getattr(ns, name)) is not None:
                os.environ["SNAKEHEAD_GC_" + name.upper()] = str(value)
    exe = build(ns.out / ("tsan" if ns.tsan else "sanitized" if ns.sanitize else "plain"),
                sanitize=ns.sanitize, tsan=ns.tsan)
    result = run(exe, ns.names)
    sys.stdout.write(result.stdout)
    sys.stderr.write(result.stderr)
    return result.returncode


if __name__ == "__main__":
    raise SystemExit(main())
