# SPDX-License-Identifier: MIT
"""Builds a shvm with MIR's JIT in it: a trial (docs/design/mir-vm.md).

    python backend/vm/build.py --snakehead EXE -o DIR [--int 64|big] [--cflag=-O3] [--process]

The compiler (typed Python) is made C++ by Snakehead and compiled with a runtime of its own; `ld -r`
and objcopy make one object of it that shows one function. So shvm holds two runtimes, whose heaps
know nothing of each other."""

from __future__ import annotations

import argparse
import concurrent.futures
import pathlib
import subprocess
import sys

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parent.parent
RUNTIME = ROOT / "runtime"


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--snakehead", required=True)
    ap.add_argument("-o", "--out", type=pathlib.Path, required=True)
    ap.add_argument("--int", default="64")
    ap.add_argument("--opt", default="-O3")
    ap.add_argument("--no-vm", action="store_true", help="the object alone")
    a = ap.parse_args()
    out: pathlib.Path = a.out.resolve()
    gen = out / "cpp"
    obj = out / "obj"
    obj.mkdir(parents=True, exist_ok=True)
    if (out / "how").exists() and (out / "how").read_text() != a.opt + a.int:
        for o in obj.glob("*.o"):
            o.unlink()
    (out / "how").write_text(a.opt + a.int)
    r = subprocess.run([a.snakehead, "cpp", str(HERE.parent / "mir_lib.py"), "--int", a.int, "--release", "-o", str(gen)], capture_output=True, text=True, cwd=ROOT)
    if r.returncode != 0:
        sys.stderr.write(r.stdout + r.stderr)
        return 1
    # (the program's own main is not wanted)
    sources = [s for s in sorted(gen.glob("*.cpp")) if s.name != "mir_lib_main.cpp"] + [HERE / "shim.cpp"]
    sources += sorted((RUNTIME / "src").glob("*.cpp")) + [RUNTIME / "src" / "gc" / "gc.cpp"]
    flags = ["-std=c++20", a.opt, "-DNDEBUG", "-ffp-contract=off", "-fno-exceptions", "-fno-rtti", "-fvisibility=hidden", "-fPIC", "-ffunction-sections",
             "-fdata-sections", "-DSNAKEHEAD_NO_MODULES", *DEFINES[a.int], f"-I{RUNTIME / 'include'}", f"-I{gen}", "-w"]  # fmt: skip

    def one(s: pathlib.Path) -> str:
        o = obj / (s.stem + ".o")
        if s.parent != gen and s != HERE / "shim.cpp" and o.exists() and o.stat().st_mtime > s.stat().st_mtime:
            return ""  # (the runtime's, as it was)
        r = subprocess.run(["clang++", *flags, "-c", str(s), "-o", str(obj / (s.stem + ".o"))], capture_output=True, text=True)
        return r.stderr if r.returncode != 0 else ""

    with concurrent.futures.ThreadPoolExecutor(4) as ex:
        errors = [e for e in ex.map(one, sources) if e]
    if errors:
        sys.stderr.write("\n".join(errors)[:6000])
        return 1
    whole = out / "whole.o"
    made = out / "mir.o"
    subprocess.run(["ld", "-r", "--gc-sections", "-u", "snkmir_open", "-u", "snkmir_loop", "-e", "snkmir_open", "--force-group-allocation", "-o", str(whole),
                    *map(str, sorted(obj.glob("*.o")))], check=True)  # fmt: skip
    subprocess.run(["objcopy", "--keep-global-symbol=snkmir_open", "--keep-global-symbol=snkmir_loop", str(whole), str(made)], check=True)
    subprocess.run(["size", str(made)], check=True)
    if a.no_vm:
        return 0
    return subprocess.run([sys.executable, str(RUNTIME / "vm" / "build.py"), "-o", str(out), "--jit", f"--native-link={made}"]).returncode


DEFINES = {"64": ["-DSNAKEHEAD_INT_BITS=64"], "big": []}

if __name__ == "__main__":
    sys.exit(main())
