# SPDX-License-Identifier: MIT
"""mk.py VARIANT SRCDIR [--defs "..."]: splits the long sources, adds the recursion limit, writes $W/b/VARIANT/build.ninja (-O2, no LTO)"""
import argparse, glob, os, re, sys
S=os.environ["S"]; W=os.environ["W"]
ap=argparse.ArgumentParser(); ap.add_argument("v"); ap.add_argument("src"); ap.add_argument("--defs",default=""); ap.add_argument("--rt",default=S+"/mb/runtime"); ap.add_argument("--tag",default="")
a=ap.parse_args()
out=f"{W}/b/{a.v}"; os.makedirs(out+"/src",exist_ok=True)
def put(n,t):
    p=f"{out}/src/{n}"
    if not os.path.exists(p) or open(p).read()!=t: open(p,"w").write(t)
def split(name,text,size):
    L=text.split("\n")
    opens=[i for i,l in enumerate(L) if re.match(r"namespace \S+ \{$",l)]
    first=opens[1] if len(opens)>1 else opens[0]
    ns=L[first]; end=max(i for i,l in enumerate(L) if l.startswith("}  // namespace"))
    head="\n".join(L[:first]); body=L[first+1:end]
    parts=[];cur=[];n=0
    for i,l in enumerate(body):
        cur.append(l); n+=len(l)+1
        if n>size and l=="}" and i+1<len(body) and body[i+1]=="": parts.append(cur); cur=[]; n=0
    if cur: parts.append(cur)
    put(name+".head.inc",head)
    for k,p in enumerate(parts):
        put(f"{name}.{k}.cpp",f'#include "{name}.head.inc"\n{ns}\n'+"\n".join(p)+f"\n}}\n")
    return [f"{name}.{k}.cpp" for k in range(len(parts))]
srcs=[]
for f in sorted(glob.glob(a.src+"/*.cpp"),key=os.path.getsize,reverse=True):
    n=os.path.basename(f); t=open(f).read()
    if n=="run_check1.cpp":
        t,c=re.subn(r"(    // L11:)",r"    py::sys::setrecursionlimit(py::Int(1000000));  SNK_CHECK(11);\n\1",t,count=1); assert c==1
    if os.path.getsize(f)>2_600_000: srcs+=split(n[:-4],t,2_200_000)
    else: put(n,t); srcs.append(n)
base="-std=c++20 -ffp-contract=off -fno-exceptions -fno-rtti -Wno-reserved-module-identifier -DSNAKEHEAD_NO_MODULES -O2 "+a.defs
inc=f"-I{a.rt}/include"
L=[f"cflags = {base} {inc}",f"pflags = -w -fbracket-depth=65536 -Isrc -I{a.src}",
"rule pch\n  command = clang++ $cflags -x c++-header $in -o $out",
"rule cc\n  command = clang++ $cflags -include-pch pch.pch -c $in -o $out",
"rule ccn\n  command = clang++ $cflags -c $in -o $out",
"rule ccp\n  command = clang++ $cflags $pflags -include-pch pch.pch -c $in -o $out",
"rule link\n  command = clang++ -fuse-ld=lld -O2 -Wl,--gc-sections -Wl,-z,nostart-stop-gc @objs.rsp -lz -o $out"]
pch=sorted(glob.glob("/root/.cache/snakehead/pch/*/snakehead-pch.hpp"))[0]
L.append(f"build pch.pch: pch {pch}")
objs=[]
for s in srcs:
    o="p_"+s[:-4]+".o"; objs.append(o); L.append(f"build {o}: ccp src/{s} | pch.pch")
nopch={"core_number_tables.cpp","core_unicode.cpp","jobs.cpp","gc.cpp"}
for s in sorted(glob.glob(a.rt+"/src/*.cpp"))+[a.rt+"/src/gc/gc.cpp"]:
    o="rt_"+os.path.basename(s)[:-4]+".o"; objs.append(o)
    L.append(f"build {o}: {'ccn' if os.path.basename(s) in nopch else 'cc'} {s} | pch.pch")
h=glob.glob(W+"/hello/b/*/hashlib-*/*.o"); 
L.append(f"build native_hashlib.o: ccn {a.rt}/native/hashlib.cpp\n  cflags = $cflags -I{a.src} -isystem {a.rt}/native/hacl -isystem {a.rt}/native/hacl/include -DSNAKEHEAD_NATIVE_INSIDE")
objs.append("native_hashlib.o")
open(out+"/objs.rsp","w").write("\n".join(objs+h+sorted(glob.glob(W+"/extra/*.o"))))
L.append("build chk.exe: link "+" ".join(objs)); L.append("default chk.exe")
open(out+"/build.ninja","w").write("\n".join(L)+"\n"); print(out,len(objs))
