#!/usr/bin/env python3
"""gen.py VARIANT SRCDIR [--cflags "..."] [--ldflags "..."] [--rt DIR]: writes b/VARIANT/build.ninja that compiles the
generated C++ of SRCDIR and the runtime, as `snakehead build --release --no-debug` does but for the flags given."""
import argparse, glob, os, sys
S = os.environ.get("CHECKER_SPEED_WORK", "/tmp/checker-speed")   # where b/, tools/rt_srcs.txt and extra/*.o are (README.md)
ap = argparse.ArgumentParser()
ap.add_argument("variant"); ap.add_argument("src")
ap.add_argument("--cflags", default="-O2"); ap.add_argument("--ldflags", default="")
ap.add_argument("--rt", default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "runtime"))
ap.add_argument("--only-flags", default="", help="extra flags for program files only")
a = ap.parse_args()
out = f"{S}/b/{a.variant}"; os.makedirs(out, exist_ok=True)
base = "-std=c++20 -ffp-contract=off -fno-exceptions -fno-rtti -Wno-reserved-module-identifier -DSNAKEHEAD_NO_MODULES"
rt_srcs = [l.strip() for l in open(f"{S}/tools/rt_srcs.txt")]
nopch = {"core_number_tables.cpp", "core_unicode.cpp", "jobs.cpp", "gc.cpp"}
L = []
L.append(f"cflags = {base} {a.cflags} -I{a.rt}/include")
L.append(f"pflags = -Wno-tautological-compare -fbracket-depth=65536 -I{a.src} {a.only_flags}")
L.append("rule pch\n  command = clang++ $cflags -x c++-header $in -o $out\n  description = PCH")
L.append("rule cc\n  command = clang++ $cflags -include-pch pch.pch -c $in -o $out\n  description = CC $out")
L.append("rule ccn\n  command = clang++ $cflags -c $in -o $out\n  description = CC $out")
L.append("rule ccp\n  command = clang++ $cflags $pflags -include-pch pch.pch -c $in -o $out\n  description = CC $out")
L.append(f"rule link\n  command = clang++ -fuse-ld=lld {a.cflags} {a.ldflags} -Wl,--gc-sections -Wl,-z,nostart-stop-gc @objs.rsp -o $out\n  description = LINK")
pch_src = glob.glob("/root/.cache/snakehead/pch/*/snakehead-pch.hpp")[0]
L.append(f"build pch.pch: pch {pch_src}")
objs = []
for s in rt_srcs:
    s = s.replace("/home/user/snakehead/runtime", a.rt)
    o = "rt_" + os.path.basename(s)[:-4] + ".o"; objs.append(o)
    if os.path.basename(s) in nopch: L.append(f"build {o}: ccn {s}")
    else: L.append(f"build {o}: cc {s} | pch.pch")
for s in sorted(glob.glob(f"{a.src}/*.cpp")):
    o = "p_" + os.path.basename(s)[:-4] + ".o"; objs.append(o)
    L.append(f"build {o}: ccp {s} | pch.pch")
L.append(f"build native_hashlib.o: ccn {a.rt}/native/hashlib.cpp\n  cflags = $cflags -I{a.src} -isystem {a.rt}/native/hacl -isystem {a.rt}/native/hacl/include -DSNAKEHEAD_NATIVE_INSIDE")
objs.append("native_hashlib.o")
import glob as g2
extra = sorted(g2.glob(f"{S}/extra/*.o"))
open(f"{out}/objs.rsp", "w").write("\n".join(objs + extra))
L.append(f"build chk.exe: link {' '.join(objs)}")
L.append("default chk.exe")
open(f"{out}/build.ninja", "w").write("\n".join(L) + "\n")
print(out, len(objs))
