# SPDX-License-Identifier: MIT
"""The runtime's own C++ tests (tests/runtime/*.cpp): each built with the runtime's sources, its C
core (runtime/src/core) and the collector (runtime/src/gc) in the header form, then run; a test
exits 0 when it passes.

    python tests/runtime_test.py [--cc clang|gcc] [--sanitize | --tsan] [--store-entry] [--gc-mini[=BYTES]]

With clang it also checks that the runtime as the module `snakehead` (runtime/modules/snakehead.cppm)
defines no function of its own in the interface: such a function is not inline, and generated
code calls it where it should be a few instructions (interface_functions).

--sanitize builds with AddressSanitizer and UBSan (where the toolchain has them: not clang on
Windows here). --tsan builds with ThreadSanitizer (gcc or clang, not on Windows): the jobs tests'
threads checked for races.

--store-entry builds the runtime and the tests with SNAKEHEAD_GC_STORE_ENTRY (SPEC.md 5.3 T7's store
entry): every store into a shared holder publishes its value (store_entry.cpp tests it).
--gc-mini[=BYTES] builds them with the mini collector of the microcontrollers (runtime/src/gc/mini.cpp,
docs/design/microcontroller.md) in an arena of BYTES (default 4 MiB), so that they collect often;
with SNAKEHEAD_GC_MINI_STRESS=N in the environment, before every N-th allocation as well. A test
whose text names GC_MINI_SKIP_MARK is of the precise collector's own contract (its threads, its
statistics) and is not run there.
"""
from __future__ import annotations

import argparse
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RUNTIME = ROOT / "runtime"
GC_SOURCE = RUNTIME / "src" / "gc" / "gc.cpp"   # the collector (snakehead::gc; its headers are in runtime/include)
OUT = ROOT / "build" / "runtime_tests"

# A function LLVM may drop or merge (an inline function's, a template's, a local one): what a
# function defined in the interface should be. Any other definition is one strong symbol.
DISCARDABLE = ("linkonce", "linkonce_odr", "weak", "weak_odr", "internal", "private", "available_externally")


def interface_functions(cxx: str, out: Path) -> list[str] | None:
    """The functions the module interface defines as its own (not inline), by their mangled
    names, from the LLVM IR of an -O2 build of it (the flags below: Snakehead's language flags and -O2,
    none of the other options a snakehead build adds); None where it could not be built. A definition
    LLVM may drop or merge (DISCARDABLE) is not counted.

    In a module interface a function defined in its class is not implicitly inline, and clang 18
    does not take `constexpr` as inline there: snakehead::Int's constructor and value() were calls
    from generated code until they said `inline`. The
    module's initializer (_ZGIW...) is the interface's own by design."""
    ll = out / "snakehead_interface.ll"
    cmd = [cxx, "-std=c++20", "-O2", "-ffp-contract=off", "-fno-exceptions", "-fno-rtti",
           f"-I{ROOT / 'runtime' / 'include'}", f"-fmodule-output={out / 'snakehead_interface.pcm'}",
           "-S", "-emit-llvm", str(ROOT / "runtime" / "modules" / "snakehead.cppm"), "-o", str(ll)]
    if subprocess.run(cmd, check=False).returncode != 0:
        return None
    found = []
    for line in ll.read_text(encoding="utf-8", errors="replace").splitlines():
        if not line.startswith("define "):
            continue
        name = re.search(r'@("[^"]+"|[\w$.?@]+)\(', line)
        if line.split()[1] in DISCARDABLE or name is None or name.group(1).startswith("_ZGIW"):
            continue
        found.append(name.group(1).strip('"'))
    return found


NO_BIGINT_MARK = "runtime_test: no-bigint"
GC_MINI_SKIP_MARK = "runtime_test: not gc-mini"
MINI_SOURCE = RUNTIME / "src" / "gc" / "mini.cpp"
MINI_ARENA = 4 << 20   # (memory.cpp keeps 1.6 MB live)
TIMEOUT = 600   # seconds a test may run


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--cc", default="clang", choices=["clang", "gcc"])
    ap.add_argument("--sanitize", action="store_true")
    ap.add_argument("--tsan", action="store_true")
    ap.add_argument("--store-entry", action="store_true")
    ap.add_argument("--gc-mini", type=int, nargs="?", const=MINI_ARENA, metavar="BYTES",
                    help=f"build with the mini collector in an arena of BYTES (default {MINI_ARENA})")
    args = ap.parse_args()
    if args.sanitize and args.tsan:
        ap.error("--sanitize and --tsan cannot be combined")
    cxx = "clang++" if args.cc == "clang" else "g++"
    out = OUT / (args.cc + ("-san" if args.sanitize else "-tsan" if args.tsan else "") + ("-store" if args.store_entry else "")
                 + (f"-mini{args.gc_mini}" if args.gc_mini is not None else ""))
    out.mkdir(parents=True, exist_ok=True)
    # (-DSNAKEHEAD_DEBUG as the driver's builds with debug information: the runtime's checks and
    # the collector's, its poisoning of freed cells included)
    flags = ["-std=c++20", "-O1", "-g", "-fno-exceptions", "-fno-rtti", "-DSNAKEHEAD_NO_MODULES", "-DSNAKEHEAD_DEBUG",
             f"-I{ROOT / 'runtime' / 'include'}"]
    link = []
    if args.store_entry:
        flags.append("-DSNAKEHEAD_GC_STORE_ENTRY")
    if args.sanitize:
        flags += ["-fsanitize=address,undefined", "-fno-omit-frame-pointer"]
        link += ["-fsanitize=address,undefined"]
    if args.gc_mini is not None:
        flags += ["-DSNAKEHEAD_GC_MINI", f"-DSNAKEHEAD_GC_MINI_ARENA={args.gc_mini}u"]
    if args.tsan:
        flags += ["-fsanitize=thread", "-fno-omit-frame-pointer"]
        link += ["-fsanitize=thread"]
    if sys.platform != "win32":
        flags.append("-pthread")
        link.append("-pthread")
    exe_suffix = ".exe" if sys.platform == "win32" else ""
    obj_suffix = ".obj" if sys.platform == "win32" else ".o"
    shared = sorted((RUNTIME / "src").glob("*.cpp")) + [MINI_SOURCE if args.gc_mini is not None else GC_SOURCE]
    # the C core (runtime/src/core): C11, with the same flags but C++'s own
    core = sorted((RUNTIME / "src" / "core").glob("*.c"))
    c_flags = ["-x", "c", "-std=c11", "-ffp-contract=off", "-Wall", "-Wextra", "-Werror",
               *(f for f in flags if f not in ("-std=c++20", "-fno-exceptions", "-fno-rtti"))]
    tests = sorted((ROOT / "tests" / "runtime").glob("*.cpp"))
    if args.gc_mini is not None:
        tests = [t for t in tests if GC_MINI_SKIP_MARK not in t.read_text(encoding="utf-8")]
    # A test whose text names NO_BIGINT_MARK is of the 64-bit int that wraps (--no-bigint): built
    # with SNAKEHEAD_BIGINT 0 against a runtime built the same way; every other test with big integers.
    no_bigint = {t for t in tests if NO_BIGINT_MARK in t.read_text(encoding="utf-8")}
    runtimes: dict[bool, list[str]] = {}
    for wrap in ([False, True] if no_bigint else [False]):
        mode = ["-DSNAKEHEAD_BIGINT=0"] if wrap else []
        objects = []
        for src in shared + core:
            in_c = src.suffix == ".c"
            obj = out / (("core-" if in_c else "") + src.stem + ("-wrap" if wrap else "") + obj_suffix)
            r = subprocess.run([cxx, *(c_flags if in_c else flags), *mode, "-c", str(src), "-o", str(obj)], check=False)
            if r.returncode != 0:
                print(f"FAIL compiling {src}" + (" (SNAKEHEAD_BIGINT 0)" if wrap else ""))
                return 1
            objects.append(str(obj))
        runtimes[wrap] = objects
    failed = 0
    for test in tests:
        wrap = test in no_bigint
        objects = runtimes[wrap]
        obj = out / (test.stem + obj_suffix)
        exe = out / (test.stem + exe_suffix)
        r = subprocess.run([cxx, *flags, *(["-DSNAKEHEAD_BIGINT=0"] if wrap else []), "-c", str(test), "-o", str(obj)], check=False)
        if r.returncode == 0:
            r = subprocess.run([cxx, *objects, str(obj), *link, "-o", str(exe)], check=False)
        if r.returncode != 0:
            print(f"FAIL building {test.name}")
            failed += 1
            continue
        try:
            r = subprocess.run([str(exe)], check=False, timeout=TIMEOUT)
        except subprocess.TimeoutExpired:
            print(f"FAIL {test.name} (still running after {TIMEOUT} s)", flush=True)
            failed += 1
            continue
        print(f"{'ok  ' if r.returncode == 0 else 'FAIL'} {test.name}", flush=True)
        failed += r.returncode != 0
    if args.cc == "clang" and args.gc_mini is None:
        strong = interface_functions(cxx, out)
        if strong is None:
            print("FAIL building the module interface (runtime/modules/snakehead.cppm)")
            failed += 1
        elif strong:
            print(f"FAIL the module interface defines {len(strong)} functions that are not inline "
                  "(write `inline` on them: runtime/include/snakehead/core.hpp, SNAKEHEAD_INLINE):")
            for name in strong:
                print(f"       {name}")
            failed += 1
        else:
            print("ok   the module interface defines no function of its own")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
