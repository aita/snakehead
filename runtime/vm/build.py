# SPDX-License-Identifier: MIT
"""Builds shvm, the register VM for a desktop (docs/design/microcontroller.md):
the runtime, the mini collector and runtime/vm, with clang++.

    python runtime/vm/build.py [-o DIR] [--debug] [--profile desktop|mcu|mcu-fast] [VM OPTIONS]
        [--host-glue GLUE.cpp [--host-source SRC]... [--include DIR]... [--define D]... [--modules]]
        [--native NAME [--native-cflag=F]... [--native-link=F]...]...

prints the executable's path. Objects are kept in DIR/obj and rebuilt when their
source is newer (or a header is: any header change rebuilds everything). DIR/shvm.made has the
options it was built with.

With --host-glue, shvm is built with a program's host glue (`snakehead run` writes it,
vm_host.hpp) and its hosts' sources; --modules builds the runtime as the C++ module
snakehead, for hosts given as C++ modules (their interfaces among the sources).

With --native zlib, shvm has the standard module zlib, over the C library (runtime/native/): images of
programs that import it run. The flags are those the library is compiled and linked with; none given:
the system's library as the linker finds it. (`snakehead run` gives them.)

On x86-64 Linux, and on arm64 Linux and macOS, shvm has a JIT (docs/design/jit.md), whose stencils a clang compiles: --cxx, or where
that is another compiler the clang++ on the PATH. Where there is none, shvm is built without, which is
said once a directory. --jit: an error then; --no-jit: without (SNAKEHEAD_SHVM_JIT=1 and =0 in the
environment do the same).

The VM's options (--profile, --image, --quicken, --caches, --dispatch) are runtime/vm/profiles.py's;
the default profile is desktop. A microcontroller's profile built here is a check of its code
paths on this machine (--hot-sram does nothing here).
"""
from __future__ import annotations

import argparse
import re
import hashlib
import concurrent.futures
import os
import pathlib
import platform
import shutil
import subprocess
import sys
import time

HERE = pathlib.Path(__file__).resolve().parent
RUNTIME = HERE.parent
ROOT = RUNTIME.parent

sys.path.insert(0, str(HERE))
import profiles  # noqa: E402 (runtime/vm/profiles.py)
import system  # noqa: E402 (runtime/vm/system.py)


def newest_header() -> float:
    files = list((RUNTIME / "include").rglob("*.hpp")) + list((RUNTIME / "include").rglob("*.h"))
    files += [RUNTIME / "native" / "vm_natives.hpp", HERE / "vm.hpp", HERE / "image_format.hpp", HERE / "vm_host.hpp", HERE / "std_so.hpp", HERE / "attached.hpp", HERE / "opcodes.def", HERE / "dynamic.inc", HERE / "loading.inc", HERE / "derived.inc", HERE / "pickle.inc", HERE / "threads.inc", HERE / "record.inc", HERE / "verify.hpp"]
    files += list((RUNTIME / "src").rglob("*.inc")) + list((RUNTIME / "modules").iterdir())
    return max(f.stat().st_mtime for f in files)


def embedded_names(out: pathlib.Path) -> pathlib.Path:
    """The header that gives the names of C which the runtime's sources have (snk_..., snakehead_...: in no namespace) another beginning, for a VM
    beside a program's own runtime."""
    names: set[str] = set()
    for f in sorted(f for d in ("include", "src", "vm", "native") for f in (RUNTIME / d).rglob("*") if f.suffix in (".hpp", ".h", ".cpp", ".inc", ".in", ".py")):
        names |= set(re.findall(r"\b(?:snk|snakehead)_[a-z]\w*", f.read_text(encoding="utf-8")))
    names -= {"snakehead_vm", "snakehead_shvm_main"}
    text = "".join(f"#define {n} vm_{n}\n" for n in sorted(names))
    header = out / "embedded_names.h"
    if not header.exists() or header.read_text(encoding="utf-8") != text:
        header.write_text(text, encoding="utf-8", newline="\n")
    return header


def alone(out: pathlib.Path) -> object:
    """Holds DIR for this build until the file is closed: two test suites at once build one VM one after the other."""
    out.mkdir(parents=True, exist_ok=True)
    held = open(out / "shvm.lock", "w")
    try:
        import fcntl
    except ImportError:  # Windows
        return held
    fcntl.flock(held, fcntl.LOCK_EX)
    return held


# Where Homebrew puts LLVM's own clang: Xcode's has refused the stencils (`failed to perform tail call elimination`), LLVM's 16 to 20 take them
HOMEBREW = [f"/opt/homebrew/opt/llvm{v}/bin/clang++" for v in ("", "@20", "@19", "@18", "@17", "@16")]


def jit_stencils(a: argparse.Namespace, vm_options: dict[str, str], out: pathlib.Path) -> tuple[pathlib.Path | None, str]:
    """The header of the JIT's stencils, made in DIR, or None and why shvm is built without the JIT. Where
    only a clang is wanting (or one that can compile them), that is said, once for DIR."""
    machine = a.target.split("-")[0] if a.target else platform.machine()
    machine = {"amd64": "x86_64", "arm64": "aarch64"}.get(machine, machine)
    linux = "linux" in a.target and "android" not in a.target if a.target else sys.platform == "linux"
    mac = any(x in a.target for x in ("macos", "darwin")) if a.target else sys.platform == "darwin"
    if not (linux and machine in ("x86_64", "aarch64") or mac and machine == "aarch64") or sys.maxsize < 2 ** 32:
        return None, "the JIT is for x86-64 Linux, and arm64 Linux and macOS"
    if a.profile != "desktop" or vm_options["image"] != "ram" or vm_options["dispatch"] != "goto" or a.uses:
        return None, "the JIT is for the desktop profile, with the image in RAM and computed goto"
    said = out / "shvm.nojit"
    why = "no clang to compile its stencils with"
    for cxx in [a.jit_cxx] if a.jit_cxx else [a.cxx, "clang++", *(HOMEBREW if sys.platform == "darwin" else [])]:
        try:
            version = subprocess.run([cxx, "--version"], capture_output=True, text=True).stdout
        except OSError:
            continue
        if "clang" not in version:
            continue
        jit = HERE / "jit"
        sources = [jit / "stencils.cpp", jit / "abi.hpp", jit / "build_stencils.py"]
        header = out / ("jit_stencils-" + hashlib.sha1(b"".join([version.encode(), machine.encode(), *([b"incremental"] if a.gc == "incremental" else []), *([b"border"] if a.native_key else []), *(f.read_bytes() for f in sources)])).hexdigest()[:10] + ".h")
        if not header.exists():
            r = subprocess.run([sys.executable, str(jit / "build_stencils.py"), "-o", str(header) + ".new", "--cxx", cxx, "--gc", a.gc, "--machine", machine, *(["--border"] if a.native_key else [])], capture_output=True, text=True)
            if r.returncode != 0:
                why = f"{cxx} cannot compile its stencils: " + ((r.stderr.strip().splitlines() or ["?"])[0] if a.jit is None else r.stderr)
                continue
            os.replace(str(header) + ".new", header)
        said.unlink(missing_ok=True)
        return header, ""
    if a.jit is None and (not said.exists() or said.read_text() != why):
        print(f"note: the register VM is built without its JIT, so it only interprets: {why} (docs/design/jit.md)", file=sys.stderr)
        said.write_text(why)
    return None, why


def put_in_place(linked: pathlib.Path, exe: pathlib.Path) -> None:
    """[linked] under the name of [exe], which may be running: Windows replaces no such file, but renames it."""
    for wait in (0.0, 0.2, 0.5, 1.0, 2.0):
        time.sleep(wait)
        try:
            linked.replace(exe)
            return
        except PermissionError:
            if os.name != "nt":
                raise
    exe.replace(exe.with_name(f"{exe.name}.{os.getpid()}.old"))
    linked.replace(exe)


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("-o", "--out", default=str(ROOT / "build" / "vm"))
    ap.add_argument("--shared", type=pathlib.Path, default=ROOT / "build" / "vm", metavar="DIR", help="where the runtime's objects are kept that every "
                    "shvm with a host glue or a C library is linked with (default: build/vm of the source tree)")
    ap.add_argument("--debug", action="store_true", help="-O0 -g and the runtime's debug checks")
    ap.add_argument("--sanitize", choices=["address"],
                    help="AddressSanitizer (Clang): the free blocks of the C heap and of the collector's arenas are poisoned")
    ap.add_argument("--cxx", default=os.environ.get("CXX", "clang++"))
    ap.add_argument("--ar", default=os.environ.get("AR", "llvm-ar" if os.name == "nt" else "ar"), help="with --embed: what makes the archive")
    ap.add_argument("--target", help="build for this system (clang's --target=, x86_64-w64-windows-gnu say), not for this machine's")
    ap.add_argument("--ship", action="store_true", help="for a program to distribute (snakehead build --vm --standalone): no debug information, "
                    "no symbols, the C++ library linked in")
    ap.add_argument("--embed", action="store_true", help="not an executable but DIR/libshvm.a (shvm.lib on Windows), for a program that has a runtime of its own (the "
                    "compiler compiled by itself: tools/self_host.py): as --ship --loading, in the namespace snakehead_vm, its main being snakehead_shvm_main")
    ap.add_argument("--gc", choices=["mini", "incremental"], help=f"the collector (default {profiles.DEFAULT_GC}): the mini one, which stops the program and scans its "
                    "stack (the boards', and the default with a board's profile, --uses, --arena or --gc-measure), or the incremental one, which marks beside the program "
                    "(docs/design/vm-in-programs.md, 4)")
    ap.add_argument("--gc-stress", action="store_true", help="tests only, with --gc incremental: a whole collection at every safe point, "
                    "or with SNAKEHEAD_VM_GC_STEPS set a step that checks each mark; freed cells poisoned")
    ap.add_argument("--gc-steps", action="store_true", help="an experiment, with --gc mini and without the JIT: the mini collector marks and sweeps in short steps "
                    "(docs/design/mini-steps.md)")
    ap.add_argument("--arena", type=int,
                    help="the mini collector's arena in bytes (default 64 MiB; a small one makes it collect often)")
    ap.add_argument("--gc-measure", action="store_true",
                    help="build the collector's measurement of what moving objects would gain (docs/design/moving_gc.md)")
    ap.add_argument("--jit", action=argparse.BooleanOptionalAction, default={"1": True, "0": False}.get(os.environ.get("SNAKEHEAD_SHVM_JIT", "")),
                    help="the JIT (docs/design/jit.md; x86-64 Linux, arm64 Linux and macOS, the desktop profile), which is built in where it can be unless "
                    "--no-jit is given; --jit: an error where it cannot; SNAKEHEAD_VM_JIT=off turns it off in a run")
    ap.add_argument("--mir", metavar="EXE", help="x86-64 Linux, with the JIT: MIR's JIT as well (docs/design/mir-vm.md), whose compiler is typed Python that this snakehead "
                    "makes C++ of; some 4.4 MB. It is off unless a run has SNAKEHEAD_VM_MIR=1000")
    ap.add_argument("--jit-cxx", metavar="CLANG", help="the clang that compiles the JIT's stencils (--cxx, or the clang++ on the PATH; on macOS then Homebrew's llvm)")
    ap.add_argument("--loading", action="store_true", help="for a program that loads modules (importlib.import_module; docs/design/loading.md): "
                    "the import and the check of what it loads")
    ap.add_argument("--native-key", metavar="FILE", help="with --loading, Linux: modules compiled to C++ too (libNAME.so, `snakehead build --lib`): the C++ unit with the key that "
                    "they must have, which the compiler writes (compiler/ocaml/src/driver/loadable.ml)")
    ap.add_argument("--std-key", metavar="FILE", help="Linux: standard modules compiled to C++ (docs/design/stdlib-so.md): the C++ unit with the key that their library "
                    "must have, which the compiler writes (compiler/ocaml/src/driver/std_library.ml); default: DIR/std_key.cpp, where the compiler has put one")
    ap.add_argument("--host-glue", help="a program's host glue (snakehead build --vm -X host-glue writes IMAGE.host.cpp)")
    ap.add_argument("--host-source", action="append", default=[], help="a host's C++ source or module interface")
    ap.add_argument("--include", action="append", default=[], help="an include directory of the hosts")
    ap.add_argument("--define", action="append", default=[], help="a macro the hosts are compiled with")
    ap.add_argument("--modules", action="store_true", help="the runtime as the C++ module snakehead (hosts that are modules)")
    ap.add_argument("--host-main", help="the host's own driver, with main() (main in [host]), in place of shvm's; "
                    "the glue then links the program's image in")
    ap.add_argument("--uses", help="a VM with the instructions and natives of one image only (the header `snakehead build --vm -X uses` "
                    "writes), as a board's firmware for a program is built: a check of it on this machine, shvm-one")
    ap.add_argument("--native", action="append", default=[], choices=sorted(profiles.NATIVE), help="a standard module over a C library")
    ap.add_argument("--native-cflag", action="append", default=[], help="a flag the bindings are compiled with")
    ap.add_argument("--native-link", action="append", default=[], help="a flag or an object the libraries are linked with")
    profiles.add_arguments(ap, "desktop")
    a = ap.parse_args()
    if a.embed:
        a.ship = True
        if a.host_glue or a.host_main or a.modules:
            ap.error("--embed: shvm alone, without a program's hosts")
        a.loading, a.native = True, sorted({"hashlib", *a.native})
        if a.native != ["hashlib"]:
            ap.error("--embed: of the C libraries' modules, hashlib alone (shvm_main.cpp)")
    if a.gc == "incremental" and a.profile != "desktop":
        ap.error("--gc incremental: a board has the mini collector")
    if a.gc == "incremental" and (a.arena is not None or a.gc_measure):
        ap.error("--arena and --gc-measure are the mini collector's")
    if a.gc_steps:
        if a.gc == "incremental" or a.jit:
            ap.error("--gc-steps is the mini collector's, without the JIT")
        a.gc, a.jit = "mini", False
    if a.gc is None:
        a.gc = "mini" if a.profile != "desktop" or a.uses or a.arena is not None or a.gc_measure else profiles.DEFAULT_GC
    if a.arena is None:
        a.arena = 64 << 20
    vm_options = profiles.options(a)
    out = pathlib.Path(a.out)
    held = alone(out)  # noqa: F841 (closed when this ends)
    flags = ["-std=c++20", "-ffp-contract=off", "-fno-exceptions", "-fno-rtti",
             *(["-DSNAKEHEAD_GC_MINI", f"-DSNAKEHEAD_GC_MINI_ARENA={a.arena}u"] if a.gc == "mini" else
               ["-DSNAKEHEAD_GC_CONSERVATIVE"]),
             *(["-DSNAKEHEAD_GC_STRESS", "-DSNAKEHEAD_GC_POISON=1"] if a.gc_stress else []), f"-I{RUNTIME / 'include'}"]
    if not a.ship:
        # (lines for a backtrace and a profiler; all of -g only to debug the VM: it is a fifth of vm.cpp's compile time)
        flags.append("-g" if a.debug else "-g1")
    flags += ["-O0", "-DSNAKEHEAD_DEBUG"] if a.debug else ["-O2"]
    windows = "windows" in a.target if a.target else os.name == "nt"
    gnu = a.target is not None and a.target.endswith("-gnu")   # (MinGW's libraries, not MSVC's)
    if a.ship and gnu:
        print("note: MinGW is not supported for a program to distribute (its C++ library and runtime have licences whose notices "
              "a bundle does not carry): build shvm on Windows, with MSVC's libraries", file=sys.stderr)
    target = [f"--target={a.target}"] if a.target else []
    flags += target
    if windows and not gnu:
        flags += [*([] if a.ship else ["-gcodeview"]), "-D_CRT_SECURE_NO_WARNINGS"]
    if a.sanitize:
        flags += [f"-fsanitize={a.sanitize}", "-fno-omit-frame-pointer"]
    if a.gc_steps:
        flags.append("-DSNAKEHEAD_GC_MINI_STEPS")
    if a.gc_measure:
        flags.append("-DSNAKEHEAD_GC_MINI_MEASURE")
    if a.modules:
        flags += ["-DSNAKEHEAD_VM_MODULES", "-Wno-reserved-module-identifier"]
    else:
        flags.append("-DSNAKEHEAD_NO_MODULES")
    flags += profiles.defines(vm_options, board=False)
    if a.embed:   # (two runtimes in one program, each with its collector and its switches)
        flags += ["-Dsnakehead=snakehead_vm", "-DSNAKEHEAD_VM_EMBEDDED", f"-I{HERE}", "-include", str(embedded_names(out)), *(f"-DSNAKEHEAD_VM_WITH_{n.upper()}" for n in sorted(set(a.native)))]
    stencils, why_not = jit_stencils(a, vm_options, out) if a.jit is not False else (None, "")
    if a.jit and stencils is None:
        print(f"build.py: --jit: {why_not}", file=sys.stderr)
        return 1
    if stencils is not None:
        flags.append("-DSNAKEHEAD_VM_JIT=1")
    mir: list[str] = []
    if a.mir:
        if stencils is None or a.target or not sys.platform.startswith("linux") or platform.machine() != "x86_64":
            print("build.py: --mir: " + (why_not or "its code is for x86-64 Linux alone, and for the machine it is built on"), file=sys.stderr)
            return 1
        r = subprocess.run([sys.executable, str(ROOT / "backend" / "vm" / "build.py"), "--snakehead", str(pathlib.Path(a.mir).resolve()), "-o", str(out / "mir"), "--cxx", a.cxx, "--no-vm"],
                           stdout=sys.stderr)
        if r.returncode != 0:
            return 1
        mir = [str(out / "mir" / "mir.o")]
        flags.append("-DSNAKEHEAD_VM_MIR")
    if a.loading:
        flags.append("-DSNAKEHEAD_VM_LOADING=1")
        if "hashlib" not in a.native:   # (what the standard modules' image calls: compiler/ocaml/src/semantic/given_std.ml)
            a.native.append("hashlib")
    if a.gc == "incremental":   # (threading: runtime/vm/threads.inc)
        flags.append("-DSNAKEHEAD_VM_THREADS=1")
    if a.native_key:   # (the VM with the border that a program compiled to C++ has: docs/design/vm-in-programs.md, 3)
        flags.append("-DSNAKEHEAD_VM_BORDER=1")
    if a.std_key is None and not a.loading and not a.ship and (out / "std_key.cpp").exists() and a.gc == "incremental" and not (a.host_glue or a.target or a.sanitize or a.gc_stress or a.modules):
        a.std_key = str(out / "std_key.cpp")
    if a.std_key:
        flags.append("-DSNAKEHEAD_VM_STD=1")
    headers = newest_header()
    # the objects of each set of flags in their own directory: a changed flag rebuilds them
    # (with a host glue or a C library, the runtime's objects are shared with every such build, in build/vm, and
    # the hosts' own are this program's, in DIR)
    key = "obj-" + hashlib.sha1(" ".join([a.cxx, *flags]).encode()).hexdigest()[:10]
    objdir = (a.shared if a.host_glue or a.native and not a.ship else out) / key
    objdir.mkdir(parents=True, exist_ok=True)
    if stencils is not None:
        # their bytes: a header in the objects' directory (its time stamp a header's)
        made = objdir / "jit_stencils.h"
        if not made.exists() or made.read_bytes() != stencils.read_bytes():
            shutil.copyfile(stencils, made)
    hostdir = out / (key + "-host")
    # (a binding compiled against another library's header is another object)
    nativedir = out / (key + "-native-" + hashlib.sha1(" ".join(sorted(set(a.native)) + a.native_cflag + a.native_link).encode()).hexdigest()[:10])
    if a.native:
        nativedir.mkdir(parents=True, exist_ok=True)
    hostdir.mkdir(parents=True, exist_ok=True)
    host_flags = [f"-I{HERE}"] + [f"-I{d}" for d in a.include] + [f"-D{d}" for d in a.define]
    if a.modules:
        host_flags += [f"-fprebuilt-module-path={objdir}", f"-fprebuilt-module-path={hostdir}"]

    def run(cmd: list[str], src: pathlib.Path) -> str:
        r = subprocess.run(cmd, capture_output=True, text=True)
        # (Windows: a scanner may have the file just written open as the compiler gives it its name)
        for _ in range(4 if os.name == "nt" else 0):
            if r.returncode == 0 or "permission denied" not in r.stderr:
                break
            time.sleep(1)
            r = subprocess.run(cmd, capture_output=True, text=True)
        return f"{src}:\n{r.stderr}" if r.returncode != 0 else ""

    def compile_one(src: pathlib.Path, extra: list[str] = [], newest: float = 0.0, where: pathlib.Path = objdir) -> tuple[pathlib.Path, str]:
        obj = where / (src.stem + ".o")
        if obj.exists() and obj.stat().st_mtime > max(src.stat().st_mtime, headers, newest):
            return obj, ""
        return obj, run([a.cxx, *flags, *extra, "-c", str(src), "-o", str(obj)], src)

    def compile_c(src: pathlib.Path, c_flags: list[str], where: pathlib.Path) -> tuple[pathlib.Path, str]:
        obj = where / (src.stem + ".o")
        if obj.exists() and obj.stat().st_mtime > src.stat().st_mtime:
            return obj, ""
        return obj, run([a.cxx, *c_flags, "-c", str(src), "-o", str(obj)], src)

    # a module interface: its BMI (named as the module, where -fprebuilt-module-path finds it), then
    # its object from the BMI
    def interface(src: pathlib.Path, extra: list[str], where: pathlib.Path, newest: float = 0.0) -> tuple[pathlib.Path, str]:
        m = re.search(r"^export\s+module\s+([\w.]+)\s*;", src.read_text(encoding="utf-8"), re.M)
        if m is None:
            return src, f"{src}: no `export module NAME;`"
        pcm = where / (m.group(1) + ".pcm")
        obj = where / (m.group(1) + ".pcm.o")
        if obj.exists() and obj.stat().st_mtime > max(src.stat().st_mtime, headers, newest):
            return obj, ""
        e = run([a.cxx, *flags, *extra, "--precompile", str(src), "-o", str(pcm)], src)
        # (its object from the BMI: the modules it imports found as the BMI was)
        mods = [f for f in extra if f.startswith("-fprebuilt-module-path=")]
        return obj, e or run([a.cxx, *flags, *mods, "-Wno-unused-command-line-argument", "-c", str(pcm), "-o", str(obj)], src)

    objects: list[pathlib.Path] = []
    errors: list[str] = []
    if a.modules:
        # the runtime's interface first: everything else imports it
        # (with the runtime's flags only: it is shared by programs whose hosts have other flags)
        rt, e = interface(RUNTIME / "modules" / "snakehead.cppm", [f"-I{HERE}"], objdir)
        objects.append(rt)
        for src in [pathlib.Path(s) for s in a.host_source if s.endswith((".cppm", ".ixx"))]:
            if not e:
                o, e = interface(src, host_flags, hostdir, rt.stat().st_mtime)
                objects.append(o)
        if e:
            sys.stderr.write(e)
            return 1
        sources = [RUNTIME / "modules" / "snakehead_impl.cpp"]
    else:
        sources = sorted((RUNTIME / "src").glob("*.cpp"))
    sources += [RUNTIME / "src" / "gc" / ("mini.cpp" if a.gc == "mini" else "gc.cpp")]
    if a.profile == "desktop":
        # the functions of the system that stdlib/ calls: their C unit, and the VM's natives for them
        c_unit, natives = system.write(objdir)
        sources.append(natives)
    hosts = [pathlib.Path(s) for s in a.host_source if not s.endswith((".cppm", ".ixx"))]
    if a.host_glue:
        hosts.append(pathlib.Path(a.host_glue))
    if a.host_main:
        hosts.append(pathlib.Path(a.host_main))
    else:
        sources.append(HERE / "shvm_main.cpp")
    # what is linked in beside the VM (linked.cpp): a glue's parts are the program's, so its object too
    linked_flags: list[str] = []
    if a.profile == "desktop":
        linked_flags.append("-DSNAKEHEAD_VM_LINKED_SYSTEM")
    if a.host_glue:
        glue = pathlib.Path(a.host_glue).read_text(encoding="utf-8")
        linked_flags.append("-DSNAKEHEAD_VM_LINKED_HOST")
        if "snakehead_vm_program(std::size_t* size)" in glue:
            linked_flags.append("-DSNAKEHEAD_VM_LINKED_PROGRAM")
        if "int snakehead_vm_runner(" in glue:
            linked_flags.append("-DSNAKEHEAD_VM_LINKED_RUNNER")
    newest_bmi = max([o.stat().st_mtime for o in objects], default=0.0)
    # (the runtime's and the VM's objects with their own flags: shared by every program)
    own = [f"-I{HERE}", f"-fprebuilt-module-path={objdir}"] if a.modules else []
    with concurrent.futures.ThreadPoolExecutor(max_workers=os.cpu_count() or 4) as ex:
        # (vm.cpp first: the longest; with the JIT, built again when its stencils or jit.inc change)
        jit_files = [objdir / "jit_stencils.h", HERE / "jit" / "jit.inc", HERE / "jit" / "mir.inc", HERE / "jit" / "mir_none.inc", HERE / "jit" / "abi.hpp"] if stencils is not None else []
        uses = pathlib.Path(a.uses).resolve() if a.uses else None
        vm_dir = objdir / ("one-" + hashlib.sha1(uses.read_bytes()).hexdigest()[:10]) if uses else objdir
        vm_dir.mkdir(exist_ok=True)
        vm = ex.submit(compile_one, HERE / "vm.cpp",
                       own + ([f"-I{objdir}"] if stencils is not None else []) + ([f'-DSNAKEHEAD_VM_USES="{uses}"'] if uses else []),
                       max([f.stat().st_mtime for f in jit_files] + [objects[0].stat().st_mtime if objects else 0.0]), vm_dir)
        # (beside vm.cpp, all that waits for no other object of these)
        beside = []
        if a.loading:   # (the check ends by an exception: verify.cpp)
            beside.append(ex.submit(compile_one, HERE / "verify.cpp", [f"-I{HERE}", "-fexceptions"]))
        if a.native_key:
            own_key = pathlib.Path(a.native_key)
            beside += [ex.submit(compile_one, HERE / "native.cpp", [f"-I{HERE}"]), ex.submit(compile_one, own_key, [], 0.0, hostdir)]
        if a.std_key:
            beside += [ex.submit(compile_one, HERE / "std_so.cpp", [f"-I{HERE}"]), ex.submit(compile_one, pathlib.Path(a.std_key), [], 0.0, hostdir)]
        glue_time = pathlib.Path(a.host_glue).stat().st_mtime if a.host_glue else 0.0
        beside.append(ex.submit(compile_one, HERE / "linked.cpp", own + linked_flags, max(newest_bmi, glue_time), hostdir))
        if not a.host_main:
            # (the slot of a bundle names the C libraries: an object of theirs)
            named = [f'-DSNAKEHEAD_VM_LIBRARIES="{" ".join(sorted(set(a.native)))}"'] if a.native else []
            beside.append(ex.submit(compile_one, HERE / "attached.cpp", own + named, newest_bmi, nativedir if a.native else objdir))
        if a.profile == "desktop":
            beside.append(ex.submit(compile_c, c_unit, [*target, "-x", "c", "-std=c11", "-O2", *(["-include", str(out / "embedded_names.h")] if a.embed else []), *(["-DSNAKEHEAD_THREADS"] if a.gc == "incremental" else []), *([] if a.ship else ["-g"])], objdir))
        results = list(ex.map(lambda s: compile_one(s, own, objects[0].stat().st_mtime if objects else 0.0), sources))
        results += [b.result() for b in [vm, *beside]]
        # (the units that import a host's module, -O0 with clang 18: optimizing, it defines the
        # vtable of a module's class, strongly, in every unit that constructs one, beside the
        # module's own, and the link fails with two definitions; clang 19 emits it in the
        # module's unit only. The hosts' own code, in their modules, keeps the flags.)
        importer = host_flags + (["-O0"] if a.modules and any(s.endswith((".cppm", ".ixx")) for s in a.host_source) else [])
        results += list(ex.map(lambda s: compile_one(s, importer, newest_bmi, hostdir), hosts))
        bindings = [p for n in a.native for p in ((RUNTIME / "modules" / f"snakehead_{n}.cpp") if a.modules else (RUNTIME / "native" / f"{n}.cpp"),
                                                  RUNTIME / "native" / f"{n}_vm.cpp")]
        if a.embed:   # (nothing names what registers them, and a linker takes of an archive what is named: they are a part of shvm_main.o)
            bindings = [b for b in bindings if not b.stem.endswith("_vm")]
        kept = [RUNTIME / "native" / profiles.KEPT[n] for n in a.native if n in profiles.KEPT]
        includes = [f"-I{d}" for k in kept for d in (k, k / "include")]
        results += list(ex.map(lambda s: compile_one(s, [f"-I{HERE}", *includes, *own, *a.native_cflag], newest_bmi, nativedir), bindings))
        # (their C: snakehead build gives the objects by --native-link)
        if not a.native_link:
            c_flags = [f for f in flags if f != "-std=c++20" and f not in ("-fno-rtti", "-fno-exceptions")] + ["-x", "c", *includes]
            results += list(ex.map(lambda s: compile_c(s, c_flags, nativedir), [s for k in kept for s in sorted(k.glob("*.c"))]))
    errors = [e for _, e in results if e]
    if errors:
        sys.stderr.write("\n".join(errors))
        return 1
    results = [(o, "") for o in objects] + results
    if a.embed:
        archive = out / ("shvm.lib" if windows and not gnu else "libshvm.a")
        linked = archive.with_name(archive.name + ".new")
        linked.unlink(missing_ok=True)
        r = subprocess.run([a.ar, "rcs", str(linked), *[str(o) for o, _ in results], *mir], stdout=sys.stderr)
        if r.returncode != 0:
            return 1
        linked.replace(archive)
        print(archive)
        return 0
    exe = out / (("shvm-one" if a.uses else "shvm") + (".exe" if windows else ""))
    # linked beside and renamed: the one there may be running
    linked = exe.with_name(exe.name + ".new")
    natives = a.native_link or [f for n in a.native for f in profiles.NATIVE[n]]
    # (Windows: the stack Linux gives, as compiler/ocaml/src/driver/toolchain.ml's executables; MinGW's
    # libraries linked in, whose C++ one in a DLL would not take the collector's operator new)
    libraries = (["-static", "-Wl,--stack,8388608", "-ldbghelp", "-lbcrypt", "-lpthread"] if gnu else ["-Wl,/STACK:8388608"]) if windows else ["-lpthread", "-lm"]
    if a.ship and gnu:
        libraries.append("-s")
    elif a.ship and not windows and sys.platform != "darwin":
        libraries += ["-s", "-static-libstdc++", "-static-libgcc"]
    # (MSVC's linker writes notes on stdout, whose one line is shvm's path)
    r = subprocess.run([a.cxx, *flags, *(["-rdynamic"] if a.native_key or a.std_key else []), "-o", str(linked), *[str(o) for o, _ in results], *mir, *natives, *libraries], stdout=sys.stderr)
    if r.returncode != 0:
        return 1
    put_in_place(linked, exe)
    # what it was built with: the compiler's driver runs this script only where that is something else,
    # or a source is newer (compiler/ocaml/src/cli/vm_cmd.ml, built)
    (out / "shvm.made").write_text("\n".join([*sys.argv[1:], os.environ.get("CXX", ""), os.environ.get("SNAKEHEAD_SHVM_JIT", "")]) + "\n", newline="\n")
    print(exe)
    return 0


if __name__ == "__main__":
    sys.exit(main())
