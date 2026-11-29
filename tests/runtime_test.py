"""The runtime's own C++ tests (tests/runtime/*.cpp): each built with the runtime's sources and
the collector (gc) in the header form, then run; a test exits 0 when it passes.

    python tests/runtime_test.py [--cc clang|gcc] [--sanitize]

--sanitize builds with AddressSanitizer and UBSan (where the toolchain has them: not clang on
Windows here).
"""
from __future__ import annotations

import argparse
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
REPO = ROOT.parent
OUT = ROOT / "build" / "runtime_tests"


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--cc", default="clang", choices=["clang", "gcc"])
    ap.add_argument("--sanitize", action="store_true")
    args = ap.parse_args()
    cxx = "clang++" if args.cc == "clang" else "g++"
    out = OUT / (args.cc + ("-san" if args.sanitize else ""))
    out.mkdir(parents=True, exist_ok=True)
    flags = ["-std=c++20", "-O1", "-g", "-fno-exceptions", "-fno-rtti", "-DSNAKEHEAD_NO_MODULES",
             f"-I{ROOT / 'runtime' / 'include'}", f"-I{ROOT}"]
    link = []
    if args.sanitize:
        flags += ["-fsanitize=address,undefined", "-fno-omit-frame-pointer"]
        link += ["-fsanitize=address,undefined"]
    if sys.platform != "win32":
        flags.append("-pthread")
        link.append("-pthread")
    exe_suffix = ".exe" if sys.platform == "win32" else ""
    obj_suffix = ".obj" if sys.platform == "win32" else ".o"
    shared = sorted((ROOT / "runtime" / "src").glob("*.cpp")) + [ROOT / "gc" / "gc.cpp"]
    objects = []
    for src in shared:
        obj = out / (src.stem + obj_suffix)
        r = subprocess.run([cxx, *flags, "-c", str(src), "-o", str(obj)], check=False)
        if r.returncode != 0:
            print(f"FAIL compiling {src}")
            return 1
        objects.append(str(obj))
    failed = 0
    for test in sorted((ROOT / "tests" / "runtime").glob("*.cpp")):
        obj = out / (test.stem + obj_suffix)
        exe = out / (test.stem + exe_suffix)
        r = subprocess.run([cxx, *flags, "-c", str(test), "-o", str(obj)], check=False)
        if r.returncode == 0:
            r = subprocess.run([cxx, *objects, str(obj), *link, "-o", str(exe)], check=False)
        if r.returncode != 0:
            print(f"FAIL building {test.name}")
            failed += 1
            continue
        r = subprocess.run([str(exe)], check=False)
        print(f"{'ok  ' if r.returncode == 0 else 'FAIL'} {test.name}")
        failed += r.returncode != 0
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
