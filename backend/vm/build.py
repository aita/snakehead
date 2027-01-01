# SPDX-License-Identifier: MIT
"""Builds a shvm with MIR's JIT in it (docs/design/mir-vm.md), for work on that; `runtime/vm/build.py --mir EXE` is for all else, and has the object from here.

    python backend/vm/build.py --snakehead EXE -o DIR [--int 64|big] [--opt=-O3] [--cxx CXX] [--no-vm]

The compiler (typed Python) is made C++ by Snakehead and compiled with a runtime of its own; `ld -r`
and objcopy make one object of it that shows one function. So shvm holds two runtimes, whose heaps
know nothing of each other."""

from __future__ import annotations

import argparse
import concurrent.futures
import hashlib
import pathlib
import re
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
    ap.add_argument("--cxx", default="clang++")
    ap.add_argument("--no-vm", action="store_true", help="the object alone")
    a = ap.parse_args()
    out: pathlib.Path = a.out.resolve()
    gen = out / "cpp"
    obj = out / "obj"
    obj.mkdir(parents=True, exist_ok=True)
    if (out / "how").exists() and (out / "how").read_text() != a.opt + a.int + a.cxx:
        for o in obj.glob("*.o"):
            o.unlink()
    (out / "how").write_text(a.opt + a.int + a.cxx)
    r = subprocess.run([a.snakehead, "emit", "cpp", str(HERE.parent / "mir_lib.py"), "--config=build.int=" + (a.int if a.int.isdigit() else f'"{a.int}"'), "-o", str(gen)], capture_output=True, text=True, cwd=ROOT)
    if r.returncode != 0:
        sys.stderr.write(r.stdout + r.stderr)
        return 1
    # (the natives whose effects are known: a line's third word; whoever has none may do anything)
    lines = [x for x in (HERE.parent / "snkpy" / "natives.sig").read_text().splitlines() if len(x.split()) > 1 and x[0] != "#"]
    (gen / "natives_sig.inc").write_text("static const unsigned char natives_sig[] = {" + ",".join(map(str, "\n".join(lines).encode())) + "};\n")
    # (the program's own main is not wanted)
    sources = [s for s in sorted(gen.glob("*.cpp")) if s.name != "mir_lib_main.cpp"] + [HERE / "shim.cpp"]
    sources += sorted((RUNTIME / "src").glob("*.cpp")) + [RUNTIME / "src" / "gc" / "gc.cpp"]
    flags = ["-std=c++20", a.opt, "-DNDEBUG", "-ffp-contract=off", "-fno-exceptions", "-fno-rtti", "-fvisibility=hidden", "-fPIC", "-ffunction-sections",
             "-fdata-sections", "-DSNAKEHEAD_NO_MODULES", *DEFINES[a.int], f"-I{RUNTIME / 'include'}", f"-I{gen}", "-w"]  # fmt: skip

    if "Free Software Foundation" in subprocess.run([a.cxx, "--version"], capture_output=True, text=True).stdout:
        flags.append("-fno-gnu-unique")  # (objcopy makes no such symbol local, and the two runtimes would meet)
    # (what any file of the runtime's may include: an object of the same source with other headers has other layouts)
    headers = sorted(f for where in ("include", "src") for f in (RUNTIME / where).rglob("*") if f.suffix in (".hpp", ".inc", ".h"))
    runtime_is = hashlib.sha256(b"\0".join([" ".join(flags).encode()] + [b for f in headers for b in (str(f).encode(), f.read_bytes())])).digest()
    includes: dict[pathlib.Path, list[pathlib.Path]] = {}

    def needs(s: pathlib.Path) -> list[pathlib.Path]:
        """A generated file, and those that it includes."""
        seen = [s]
        for f in seen:
            if f not in includes:
                includes[f] = [gen / n for n in re.findall(r'^#include "([^"]+)"', f.read_text(), re.M) if (gen / n).exists()]
            seen += [x for x in includes[f] if x not in seen]
        return seen

    def object_of(s: pathlib.Path) -> pathlib.Path:
        """(The runtime and the program both have a math.cpp.)"""
        return obj / (("" if s.parent == gen else "runtime.") + s.stem + ".o")

    def one(s: pathlib.Path) -> str:
        o = object_of(s)
        made = o.with_suffix(".of")
        # (by what the files say: a generated one is written anew each time, and a checkout changes the times)
        said = hashlib.sha256(b"\0".join([f.read_bytes() for f in sorted(needs(s))]) + runtime_is).hexdigest()
        if o.exists() and made.exists() and made.read_text() == said:
            return ""
        made.unlink(missing_ok=True)
        r = subprocess.run([a.cxx, *flags, "-c", str(s), "-o", str(o)], capture_output=True, text=True)
        if r.returncode == 0:
            made.write_text(said)
        return r.stderr if r.returncode != 0 else ""

    with concurrent.futures.ThreadPoolExecutor(4) as ex:
        errors = [e for e in ex.map(one, sources) if e]
    if errors:
        sys.stderr.write("\n".join(errors)[:6000])
        return 1
    whole = out / "whole.o"
    made = out / "mir.o"
    subprocess.run(["ld", "-r", "--gc-sections", "-u", "snkmir_open", "-u", "snkmir_loop", "-u", "snkmir_tidy", "-u", "snkmir_note", "-e", "snkmir_open", "--force-group-allocation", "-o", str(whole),
                    *[str(object_of(s)) for s in sources]], check=True)  # fmt: skip
    # (what the runtime's files do before main waits for the first request: shim.cpp, start_runtime)
    subprocess.run(["objcopy", "--keep-global-symbol=snkmir_open", "--keep-global-symbol=snkmir_loop", "--keep-global-symbol=snkmir_tidy", "--keep-global-symbol=snkmir_note",
                    "--rename-section", ".init_array=mir_starts,alloc,load,data,contents", str(whole), str(made)], check=True)
    subprocess.run(["size", str(made)], check=True, stdout=sys.stderr)
    if a.no_vm:
        return 0
    return subprocess.run([sys.executable, str(RUNTIME / "vm" / "build.py"), "-o", str(out), "--jit", f"--native-link={made}"]).returncode


DEFINES = {"64": ["-DSNAKEHEAD_INT_BITS=64"], "big": []}

if __name__ == "__main__":
    sys.exit(main())
