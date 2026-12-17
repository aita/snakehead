# SPDX-License-Identifier: MIT
"""Builds shvm, the register VM for a desktop (docs/design/microcontroller.md):
the runtime, the mini collector and runtime/vm, with clang++.

    python runtime/vm/build.py [-o DIR] [--debug]

prints the executable's path. Objects are kept in DIR/obj and rebuilt when their
source is newer (or a header is: any header change rebuilds everything).
"""
from __future__ import annotations

import argparse
import hashlib
import concurrent.futures
import os
import pathlib
import subprocess
import sys

HERE = pathlib.Path(__file__).resolve().parent
RUNTIME = HERE.parent
ROOT = RUNTIME.parent


def newest_header() -> float:
    files = list((RUNTIME / "include").rglob("*.hpp")) + list((RUNTIME / "include").rglob("*.h"))
    files += [HERE / "vm.hpp", HERE / "opcodes.def", HERE / "dynamic.inc"]
    return max(f.stat().st_mtime for f in files)


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("-o", "--out", default=str(ROOT / "build" / "vm"))
    ap.add_argument("--debug", action="store_true", help="-O0 -g and the runtime's debug checks")
    ap.add_argument("--cxx", default=os.environ.get("CXX", "clang++"))
    ap.add_argument("--arena", type=int, default=64 << 20,
                    help="the collector's arena in bytes (default 64 MiB; a small one makes it collect often)")
    ap.add_argument("--gc-measure", action="store_true",
                    help="build the collector's measurement of what moving objects would gain (docs/design/moving_gc.md)")
    a = ap.parse_args()
    out = pathlib.Path(a.out)
    flags = ["-std=c++20", "-ffp-contract=off", "-fno-exceptions", "-fno-rtti", "-DSNAKEHEAD_NO_MODULES",
             "-DSNAKEHEAD_GC_MINI", f"-DSNAKEHEAD_GC_MINI_ARENA={a.arena}u", f"-I{RUNTIME / 'include'}", "-g"]
    flags += ["-O0", "-DSNAKEHEAD_DEBUG"] if a.debug else ["-O2"]
    if a.gc_measure:
        flags.append("-DSNAKEHEAD_GC_MINI_MEASURE")
    sources = sorted((RUNTIME / "src").glob("*.cpp")) + [RUNTIME / "src" / "gc" / "mini.cpp", HERE / "vm.cpp",
                                                          HERE / "shvm_main.cpp"]
    headers = newest_header()
    # the objects of each set of flags in their own directory: a changed flag rebuilds them
    objdir = out / ("obj-" + hashlib.sha1(" ".join([a.cxx, *flags]).encode()).hexdigest()[:10])
    objdir.mkdir(parents=True, exist_ok=True)

    def compile_one(src: pathlib.Path) -> tuple[pathlib.Path, str]:
        obj = objdir / (src.stem + ".o")
        if obj.exists() and obj.stat().st_mtime > max(src.stat().st_mtime, headers):
            return obj, ""
        r = subprocess.run([a.cxx, *flags, "-c", str(src), "-o", str(obj)], capture_output=True, text=True)
        return obj, (f"{src}:\n{r.stderr}" if r.returncode != 0 else "")

    with concurrent.futures.ThreadPoolExecutor(max_workers=os.cpu_count() or 4) as ex:
        results = list(ex.map(compile_one, sources))
    errors = [e for _, e in results if e]
    if errors:
        sys.stderr.write("\n".join(errors))
        return 1
    exe = out / "shvm"
    r = subprocess.run([a.cxx, *flags, "-o", str(exe), *[str(o) for o, _ in results], "-lpthread", "-lm"])
    if r.returncode != 0:
        return 1
    print(exe)
    return 0


if __name__ == "__main__":
    sys.exit(main())
