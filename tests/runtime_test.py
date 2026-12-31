# SPDX-License-Identifier: MIT
"""The runtime's own C++ tests (tests/runtime/*.cpp): each built with the runtime's sources and
the collector (runtime/src/gc) in the header form, then run; a test exits 0 when it passes.

    python tests/runtime_test.py [--cc clang|gcc] [--sanitize | --tsan] [--store-entry] [--gc-mini[=BYTES]]

With clang it also checks that the runtime as the module `snakehead` (runtime/modules/snakehead.cppm)
defines no function of its own in the interface: such a function is not inline, and generated
code calls it where it should be a few instructions (interface_functions).

--sanitize builds with AddressSanitizer and UBSan (where the toolchain has them: not clang on
Windows here). --tsan builds with ThreadSanitizer (gcc or clang, not on Windows): the jobs tests'
threads checked for races.

--store-entry builds the runtime and the tests with SNAKEHEAD_GC_STORE_ENTRY (SPEC.md 5.3 T7's store
entry): every store into a shared holder publishes its value (store_entry.cpp tests it).
A test whose text names THREADS_MARK is of a program with threads (runtime/include/snakehead/threads.hpp):
built with SNAKEHEAD_THREADS against a runtime built the same way. Sources compile in parallel
(--jobs N, default the machine's cores).
--gc-mini[=BYTES] builds them with the mini collector of the microcontrollers (runtime/src/gc/mini.cpp,
docs/design/microcontroller.md) in an arena of BYTES (default 4 MiB), so that they collect often;
with SNAKEHEAD_GC_MINI_STRESS=N in the environment, before every N-th allocation as well. A test
whose text names GC_MINI_SKIP_MARK is of the precise collector's own contract (its threads, its
statistics) and is not run there.
"""
from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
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
THREADS_MARK = "runtime_test: threads"
MINI_SOURCE = RUNTIME / "src" / "gc" / "mini.cpp"
MINI_ARENA = 4 << 20   # (memory.cpp keeps 1.6 MB live)
TIMEOUT = 600   # seconds a test may run


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--cc", default="clang", choices=["clang", "gcc"])
    ap.add_argument("--sanitize", action="store_true")
    ap.add_argument("--tsan", action="store_true")
    ap.add_argument("--store-entry", action="store_true")
    ap.add_argument("--gc-freeze", action="store_true", help="with --gc-mini: with what gc.freeze() needs (docs/design/freeze.md)")
    ap.add_argument("--gc-steps", action="store_true", help="with --gc-mini: its marks and sweeps by steps (docs/design/mini-steps.md)")
    ap.add_argument("--gc-mini", type=int, nargs="?", const=MINI_ARENA, metavar="BYTES",
                    help=f"build with the mini collector in an arena of BYTES (default {MINI_ARENA})")
    ap.add_argument("--jobs", type=int, default=os.cpu_count() or 1, metavar="N", help="compile N sources at a time")
    ap.add_argument("--only", metavar="TEXT", help="only the tests whose file name holds TEXT")
    args = ap.parse_args()
    if args.sanitize and args.tsan:
        ap.error("--sanitize and --tsan cannot be combined")
    cxx = "clang++" if args.cc == "clang" else "g++"
    out = OUT / (args.cc + ("-san" if args.sanitize else "-tsan" if args.tsan else "") + ("-store" if args.store_entry else "")
                 + (f"-mini{args.gc_mini}" if args.gc_mini is not None else ""))
    out.mkdir(parents=True, exist_ok=True)
    # (-DSNAKEHEAD_DEBUG as the driver's dev builds: the runtime's checks and
    # the collector's, its poisoning of freed cells included)
    flags = ["-std=c++20", "-O1", "-g", "-fno-exceptions", "-fno-rtti", "-DSNAKEHEAD_NO_MODULES", "-DSNAKEHEAD_DEBUG",
             f"-I{ROOT / 'runtime' / 'include'}"]
    link = []
    if args.store_entry:
        flags.append("-DSNAKEHEAD_GC_STORE_ENTRY")
    if args.sanitize:
        flags += ["-fsanitize=address,undefined", "-fno-sanitize-recover=undefined", "-fno-omit-frame-pointer"]
        link += ["-fsanitize=address,undefined"]
    if args.gc_mini is not None:
        flags += ["-DSNAKEHEAD_GC_MINI", f"-DSNAKEHEAD_GC_MINI_ARENA={args.gc_mini}u", *(["-DSNAKEHEAD_GC_MINI_STEPS"] if args.gc_steps else []),
                  *(["-DSNAKEHEAD_GC_FREEZE"] if args.gc_freeze else [])]
    if args.tsan:
        flags += ["-fsanitize=thread", "-fno-omit-frame-pointer"]
        link += ["-fsanitize=thread"]
    if sys.platform != "win32":
        flags.append("-pthread")
        link.append("-pthread")
    exe_suffix = ".exe" if sys.platform == "win32" else ""
    obj_suffix = ".obj" if sys.platform == "win32" else ".o"
    shared = sorted((ROOT / "runtime" / "src").glob("*.cpp")) + [MINI_SOURCE if args.gc_mini is not None else GC_SOURCE]
    tests = sorted((ROOT / "tests" / "runtime").glob("*.cpp"))
    if args.only:
        tests = [t for t in tests if args.only in t.name]
    text_of = {t: t.read_text(encoding="utf-8") for t in tests}
    if args.gc_mini is not None:
        tests = [t for t in tests if GC_MINI_SKIP_MARK not in text_of[t] and THREADS_MARK not in text_of[t]]
    # A test whose text names NO_BIGINT_MARK is of the 64-bit int that wraps (--int=native): built
    # with SNAKEHEAD_BIGINT 0 against a runtime built the same way; one that names THREADS_MARK, with
    # SNAKEHEAD_THREADS; every other test with big integers and no threads.
    modes = {"": [], "-wrap": ["-DSNAKEHEAD_BIGINT=0"], "-threads": ["-DSNAKEHEAD_THREADS"]}
    mode_of = {t: "-wrap" if NO_BIGINT_MARK in text_of[t] else "-threads" if THREADS_MARK in text_of[t] else "" for t in tests}
    units = [(src, out / (src.stem + mode + obj_suffix), modes[mode]) for mode in modes if mode in mode_of.values() for src in shared]
    units += [(t, out / (t.stem + obj_suffix), modes[mode_of[t]]) for t in tests]
    with ThreadPoolExecutor(max(args.jobs, 1)) as pool:
        codes = list(pool.map(lambda u: subprocess.run([cxx, *flags, *u[2], "-c", str(u[0]), "-o", str(u[1])], check=False).returncode, units))
    compiled = {u[1]: code == 0 for u, code in zip(units, codes, strict=True)}
    for src, obj, mode in units:
        if not compiled[obj] and src in shared:
            print(f"FAIL compiling {src} {' '.join(mode)}")
            return 1
    failed = 0
    for test in tests:
        objects = [str(out / (src.stem + mode_of[test] + obj_suffix)) for src in shared]
        obj = out / (test.stem + obj_suffix)
        exe = out / (test.stem + exe_suffix)
        if not compiled[obj] or subprocess.run([cxx, *objects, str(obj), *link, "-o", str(exe)], check=False).returncode != 0:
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
