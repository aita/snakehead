# SPDX-License-Identifier: MIT
"""Build a Snakehead program for a microcontroller board, with FreeRTOS and the mini collector.

    python runtime/mcu/build.py PROGRAM.py --board qemu-mps2 [-o DIR] [--run] [--arena BYTES]
    python runtime/mcu/build.py PROGRAM.py --board posix [-o DIR] [--run]
    python runtime/mcu/build.py --vm [PROGRAM.py] --board qemu-mps2 [-o DIR] [--run] [--profile P] [VM OPTIONS]

--vm builds the register VM (runtime/vm) instead of a program: the tethered REPL's device side on
the board's serial line (runtime/mcu/vm_main.cpp), which `snakehead repl --device CMD` drives;
with a PROGRAM, the program's image (`snakehead build --vm`) linked in as a constant, in flash, which the
VM runs. The VM's options are runtime/vm/profiles.py's (--profile mcu by default: the image read
in place, no caches, the dispatch loop in SRAM; mcu-fast: the image copied into RAM and
quickened).

`snakehead emit cpp` writes the program's C++; this compiles it with the runtime (runtime/src,
SNAKEHEAD_MCU on a microcontroller), the mini collector (src/gc/mini.cpp), FreeRTOS
(FREERTOS_KERNEL_PATH, or --freertos DIR) and the board's files (runtime/mcu/boards/BOARD), and
links one program. Boards:

- qemu-mps2: QEMU's mps2-an385 (Cortex-M3), RAM cut to the RP2040's 264 KiB; --run runs it under
  qemu-system-arm, the program's output on stdout and its exit status QEMU's.
- posix: FreeRTOS's POSIX port on this host (its tasks are threads; one runs at a time).
- gba: a Game Boy Advance cartridge (program.gba), without FreeRTOS: one thread over
  runtime/mcu/bare. --run runs it in mGBA's core, without a window (libmgba; boards/gba/gba_run.c).
  docs/design/consoles.md.
- ps1: a PlayStation executable (program.exe), without FreeRTOS. --run runs it in a libretro core
  under OpenBIOS, without a window (boards/ps1/ps1_run.c, boards/ps1/README.md).
- The Pico (RP2040) builds with the Pico SDK's CMake: runtime/mcu/boards/pico/README.md.

docs/design/microcontroller.md.
"""

from __future__ import annotations

import argparse
import concurrent.futures
import hashlib
import os
import pathlib
import re
import shutil
import struct
import subprocess
import sys
from typing import Any

HERE = pathlib.Path(__file__).resolve().parent
RUNTIME = HERE.parent
ROOT = RUNTIME.parent

sys.path.insert(0, str(RUNTIME / "vm"))
import profiles  # noqa: E402 (runtime/vm/profiles.py: the VM's options)

COMMON_CXX = ["-std=c++20", "-ffp-contract=off", "-fno-exceptions", "-fno-rtti", "-DSNAKEHEAD_NO_MODULES",
              "-DSNAKEHEAD_GC_MINI"]


# the boards without FreeRTOS (runtime/mcu/bare): one thread, so thread_local is plain storage
BARE = ("gba", "ps1")


def bare_setup(board: str, arena: int | None, measure: bool, stats: bool, vm: bool, libstdcxx: bool) -> dict[str, Any]:
    bdir = HERE / "boards" / board
    bare = HERE / "bare"
    inc = [f"-I{RUNTIME / 'include'}", f"-I{bdir}", f"-I{bare}", f"-I{HERE / 'freertos'}", f"-I{HERE / 'host'}"]
    gba = board == "gba"
    if gba:
        arch = ["-mcpu=arm7tdmi", "-mthumb"]
        prefix = "arm-none-eabi-"
        # of the 256 KiB of slow RAM; the C heap has the rest, of which the VM's loader needs some 35 KiB
        default_arena = (160 if vm else 208) * 1024
        sources = [bdir / "start.s", bdir / "memory.s", bdir / "board.c"]
    else:
        # (small data through $gp is off: the runtime's objects and the library's need one limit)
        arch = ["-march=mips1", "-mabi=32", "-EL", "-msoft-float", "-mno-abicalls", "-fno-pic", "-G0"]
        prefix = "mipsel-none-elf-"
        default_arena = (384 if vm else 512) * 1024
        sources = [bdir / "start.s", bdir / "board.c"]
    # (its own arena and one more: what the C heap leaves, bare/snakehead_bare.cpp)
    defines = [f"-DSNAKEHEAD_GC_MINI_ARENA={arena or default_arena}u", "-DSNAKEHEAD_GC_MINI_ARENAS=2u"]
    if arena:
        defines.append("-DSNAKEHEAD_BARE_KEEP_HEAP")   # (the collector takes none of the C heap's either)
    if measure:
        defines.append("-DSNAKEHEAD_GC_MINI_MEASURE")
    return {
        "cc": prefix + "gcc", "cxx": prefix + "g++", "prefix": prefix,
        # (-fconserve-stack: no function takes in others whose frames make its own much larger. Without it a
        # message's buffer of 200 bytes, on a path never taken, was in each frame of a recursion.)
        "cflags": arch + ["-Os", "-g", "-ffunction-sections", "-fdata-sections", "-fconserve-stack"] + inc + defines,
        "cxxflags": ["-DSNAKEHEAD_MCU", "-Dthread_local=", "-fno-threadsafe-statics"] + ([] if libstdcxx else ["-DSNAKEHEAD_OUTPUT_CANNOT_FAIL"]),
        "c_sources": sources + [bare / "syscalls.c", bare / "atomic.c"] + ([] if libstdcxx else [bare / "stdio.c"]),
        # the GBA's collector in the fast RAM (32 bits wide, no wait states), as ARM code: link.ld
        # places its object there by its name
        "gc_flags": (["-marm", "-O2"] if gba else ["-O2"]) + ["-fno-lto"],
        "port": bare / "snakehead_bare.cpp", "port_flags": ["-DSNAKEHEAD_BARE_STATS"] if stats else [],
        "ldflags": arch + ["-nostartfiles", "-T", str(bdir / "link.ld"), "-Wl,--gc-sections"]
        + (["-specs=nano.specs"] if gba else []),   # (no -u _printf_float, 10 KB: the runtime prints no float by printf)
        # (GCC for mipsel-none-elf links no C library by itself)
        "libs": ["-lm"] if gba else ["-Wl,--start-group", "-lm", "-lc", "-lgcc", "-Wl,--end-group"],
    }


def gba_image(elf: pathlib.Path) -> pathlib.Path:
    """The cartridge: the ELF's bytes with the header's checksum written (the logo stays blank)."""
    rom = elf.with_suffix(".gba")
    subprocess.run(["arm-none-eabi-objcopy", "-O", "binary", str(elf), str(rom)], check=True)
    data = bytearray(rom.read_bytes())
    data[0xBD] = (-sum(data[0xA0:0xBD]) - 0x19) & 0xFF
    rom.write_bytes(data)
    return rom


def gba_runner(out: pathlib.Path) -> pathlib.Path:
    """boards/gba/gba_run.c built for this machine (needs libmgba's headers)."""
    src, exe = HERE / "boards" / "gba" / "gba_run.c", out / "gba_run"
    if not exe.exists() or exe.stat().st_mtime < src.stat().st_mtime:
        subprocess.run(["cc", "-O2", str(src), "-lmgba", "-o", str(exe)], check=True)
    return exe


def ps1_image(elf: pathlib.Path) -> pathlib.Path:
    """The PS-X EXE: a header of 2 KiB (the entry, where the program goes and its size), then the
    program's bytes to a multiple of 2 KiB. The header's text for a console's region stays blank."""
    raw, exe = elf.with_suffix(".bin"), elf.with_suffix(".exe")
    subprocess.run(["mipsel-none-elf-objcopy", "-O", "binary", str(elf), str(raw)], check=True)
    data = raw.read_bytes()
    data += bytes(-len(data) % 2048)
    symbols = subprocess.run(["mipsel-none-elf-nm", str(elf)], capture_output=True, text=True, check=True).stdout.split("\n")
    at = {line.split()[2]: int(line.split()[0], 16) for line in symbols if len(line.split()) == 3}
    header = bytearray(2048)
    header[0:8] = b"PS-X EXE"
    struct.pack_into("<IIII", header, 0x10, at["_start"], 0, at["__text_start"], len(data))
    struct.pack_into("<I", header, 0x30, at["__stack_top"])
    exe.write_bytes(bytes(header) + data)
    return exe


def ps1_command(out: pathlib.Path, exe: pathlib.Path) -> list[str]:
    """boards/ps1/ps1_run.c built for this machine (needs libretro.h), with its core and system ROM."""
    src, runner = HERE / "boards" / "ps1" / "ps1_run.c", out / "ps1_run"
    core = os.environ.get("SNAKEHEAD_PS1_CORE", "/usr/lib/x86_64-linux-gnu/libretro/mednafen_psx_libretro.so")
    rom = os.environ.get("SNAKEHEAD_PS1_ROM")
    if rom is None:
        raise SystemExit("build.py: SNAKEHEAD_PS1_ROM names the directory with OpenBIOS (runtime/mcu/boards/ps1/README.md)")
    if not runner.exists() or runner.stat().st_mtime < src.stat().st_mtime:
        subprocess.run(["cc", "-O2", "-I/usr/include/libretro-common", str(src), "-ldl", "-o", str(runner)], check=True)
    return [str(runner), core, rom, str(exe)]


def board_setup(board: str, freertos: pathlib.Path, arena: int | None, measure: bool = False,
                cpu: str = "cortex-m3") -> dict[str, Any]:
    bdir = HERE / "boards" / board
    common_inc = [f"-I{RUNTIME / 'include'}", f"-I{bdir}", f"-I{HERE / 'freertos'}", f"-I{freertos / 'include'}"]
    defines = [] if arena is None else [f"-DSNAKEHEAD_GC_MINI_ARENA={arena}"]
    if measure:
        defines.append("-DSNAKEHEAD_GC_MINI_MEASURE")
    if board == "qemu-mps2":
        # --cpu cortex-m0plus: the RP2040's instruction set (ARMv6-M, which the MPS2's Cortex-M3
        # runs too) with FreeRTOS's CM0 port, and the atomics an ARMv6-M core has no instructions
        # for from freertos/atomic_armv6m.c (docs/design/microcontroller.md, open point 3)
        m0 = cpu == "cortex-m0plus"
        port = freertos / "portable" / "GCC" / ("ARM_CM0" if m0 else "ARM_CM3")
        arch = [f"-mcpu={cpu}", "-mthumb"]
        return {
            "cc": "arm-none-eabi-gcc", "cxx": "arm-none-eabi-g++",
            "cflags": arch + ["-Os", "-g", "-ffunction-sections", "-fdata-sections"] + common_inc + [f"-I{port}"] + defines,
            "cxxflags": ["-DSNAKEHEAD_MCU"],
            "c_sources": [bdir / "board.c", port / "port.c"] + kernel_sources(freertos) + [freertos / "portable" / "MemMang" / "heap_4.c"]
            + ([port / "portasm.c", HERE / "freertos" / "atomic_armv6m.c"] if m0 else []),
            "ldflags": arch + ["-T", str(bdir / "link.ld"), "-Wl,--gc-sections", "-specs=nano.specs", "-specs=nosys.specs",
                               "-u", "_printf_float"],
            "libs": ["-lm"],
        }
    if board == "posix":
        port = freertos / "portable" / "ThirdParty" / "GCC" / "Posix"
        return {
            "cc": "gcc", "cxx": "g++",
            "cflags": ["-O1", "-g", "-pthread"] + common_inc + [f"-I{port}", f"-I{port / 'utils'}"] + defines,
            "cxxflags": [],
            "c_sources": [bdir / "board.c", port / "port.c", port / "utils" / "wait_for_event.c"] + kernel_sources(freertos)
            + [freertos / "portable" / "MemMang" / "heap_3.c"],
            "ldflags": ["-pthread"],
            "libs": ["-lm"],
        }
    raise SystemExit(f"build.py: no board {board!r} (qemu-mps2, posix, {', '.join(BARE)})")


def kernel_sources(freertos: pathlib.Path) -> list[pathlib.Path]:
    return [freertos / f for f in ("tasks.c", "list.c", "queue.c")]


def newest_header() -> float:
    """The newest of the files a source may include: the runtime's headers, the boards' and the
    host APIs', the VM's opcode list and its dynamic operations (an object older than one is compiled again)."""
    files = list((RUNTIME / "include").rglob("*.hpp")) + list((RUNTIME / "include").rglob("*.h"))
    files += list(HERE.rglob("*.hpp")) + list(HERE.rglob("*.h"))
    files += [RUNTIME / "vm" / "vm.hpp", RUNTIME / "vm" / "image_format.hpp", RUNTIME / "vm" / "vm_host.hpp", RUNTIME / "vm" / "opcodes.def", RUNTIME / "vm" / "dynamic.inc"]
    return max(f.stat().st_mtime for f in files if f.exists())


HEADERS = newest_header()


def compile_one(args: tuple[list[str], pathlib.Path, pathlib.Path]) -> str:
    cmd, src, obj = args
    if obj.exists() and obj.stat().st_mtime > max(src.stat().st_mtime, HEADERS):
        return ""
    # (under another name until it is whole: a build that is stopped leaves no object to reuse)
    part = obj.with_suffix(".part")
    r = subprocess.run(cmd + ["-c", str(src), "-o", str(part)], capture_output=True, text=True)
    if r.returncode != 0:
        return f"{src}:\n{r.stderr}"
    os.replace(part, obj)
    return ""


def argument_parser() -> argparse.ArgumentParser:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("program", nargs="?")
    ap.add_argument("--vm", action="store_true",
                    help="the register VM: its REPL, or with PROGRAM the program's image run by the VM (linked in, in flash)")
    ap.add_argument("--whole-vm", dest="vm_uses", action="store_false",
                    help="--vm PROGRAM: a VM with every instruction and native, not only those the program's image uses")
    ap.add_argument("--board", default="qemu-mps2")
    ap.add_argument("-o", "--out", default=None)
    ap.add_argument("--run", action="store_true")
    ap.add_argument("--arena", type=int, default=None, help="the collector's arena in bytes (default: the board's; without the option a "
                    "board without FreeRTOS adds what the C heap leaves, when that arena is full by three quarters)")
    ap.add_argument("--gc-measure", action="store_true",
                    help="build the collector's measurement of what moving objects would gain (docs/design/moving_gc.md)")
    ap.add_argument("--int", choices=["big", "native", "64", "32"], default=None,
                    help="the size of int (SPEC.md 3.3): of any size (big), or so many bits that wrap, without the big "
                    "integers' code; native: the board's, 32 bits (64 on posix); default: the project file's, else big")
    ap.add_argument("--size", choices=["small", "normal"], default=None,
                    help="small: the program optimised for size too, as the runtime is (-Os), and not for speed (-O2); "
                    "default: the project file's opt-level in [profile.release], else normal")
    ap.add_argument("--no-bigint", action="store_true", help="--int native")
    ap.add_argument("--libstdcxx", action=argparse.BooleanOptionalAction, default=None,
                    help="a board without FreeRTOS: link libstdc++. Without it, the default there, bare/libstdcxx.cpp gives "
                    "the few functions used, and the C heap's end is a fatal error with a message")
    ap.add_argument("--lto", action=argparse.BooleanOptionalAction, default=None,
                    help="a board without FreeRTOS: link-time optimisation of the runtime and the program, 10 to 20 KB "
                    "smaller; the default there but for --vm. --no-lto for sizes.py, which reads the link map by its files")
    ap.add_argument("--stats", action="store_true",
                    help="a board without FreeRTOS: the program's time, stack, heap and collections on its output, at its end")
    ap.add_argument("--cpu", default="cortex-m3", choices=["cortex-m3", "cortex-m0plus"],
                    help="qemu-mps2's instruction set: cortex-m0plus builds for ARMv6-M, the RP2040's")
    ap.add_argument("--gc-steps", action="store_true", help="an experiment: the mini collector marks and sweeps in short steps (docs/design/mini-steps.md)")
    ap.add_argument("--freertos", default=os.environ.get("FREERTOS_KERNEL_PATH"))
    ap.add_argument("--snakehead", default=str(ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"))
    profiles.add_arguments(ap, "mcu")
    return ap


def check_options(a: argparse.Namespace) -> None:
    """Refuses the options that do not go together, and fills in those that others decide (a.libstdcxx, a.lto)."""
    bare = a.board in BARE
    if bare and a.hot_sram is None:
        a.hot_sram = "off"   # (the dispatch loop is larger than the fast RAM these boards have to spare)
    if a.libstdcxx is None:
        a.libstdcxx = not bare
    if a.lto is None:   # (the VM is one source, kept out of it: the rest of the runtime is then smaller without)
        a.lto = bare and not a.vm
    if a.lto and not bare:
        raise SystemExit("build.py: --lto is for a board without FreeRTOS")
    if not bare and not a.libstdcxx:
        # (the library's guards of a static's start and of thread_local, which one thread needs none of)
        raise SystemExit("build.py: --no-libstdcxx is for a board without FreeRTOS")


def int_mode(a: argparse.Namespace) -> list[str]:
    """The options of `snakehead emit cpp` for the size of int."""
    if a.no_bigint and a.int not in (None, "native"):
        raise SystemExit("build.py: --no-bigint is --int native")
    size = "native" if a.no_bigint else a.int
    if a.vm and size not in (None, "big"):
        raise SystemExit("build.py: --int and --no-bigint are of programs compiled to C++, not of --vm")
    return ["-X", "native-bits=" + ("64" if a.board == "posix" else "32")] + (["--config", f"build.int={size if size in ('64', '32') else repr(size)}"] if size else [])


def emit_program(a: argparse.Namespace, gen: pathlib.Path, options: list[str]) -> bool:
    """The program's C++ in [gen]; False where it cannot be built, which is said."""
    program = pathlib.Path(a.program).resolve()
    r = subprocess.run([a.snakehead, "emit", "cpp", str(program), "-o", str(gen), *options], capture_output=True, text=True)
    if r.returncode != 0:
        sys.stderr.write(r.stderr)
        return False
    # (docs/design/native-libs.md: the C libraries are linked by snakehead build alone)
    for made in gen.glob("*.cpp"):
        if made.stem in profiles.NATIVE and f"snakehead::{made.stem}::" in made.read_text():
            sys.stderr.write(f"{program}: the standard module {made.stem} is over a C library, which the board builds do not have\n")
            return False
    return True


def emit_image(a: argparse.Namespace, gen: pathlib.Path) -> bool:
    """--vm PROGRAM: the program's image as a constant in [gen]/program_image.cpp, which the firmware links in (in flash) and
    vm_main.cpp runs, and in [gen]/vm_uses.hpp what it uses of the VM; False where the program does not build."""
    program = pathlib.Path(a.program).resolve()
    image = gen / "program.shbc"
    r = subprocess.run([a.snakehead, "build", "--vm", str(program), "-o", str(image), "-X", f"uses={gen / 'vm_uses.hpp.new'}"], capture_output=True, text=True)
    if r.returncode != 0:
        sys.stderr.write(r.stderr)
        return False
    # the instructions and natives it uses: the firmware has no others (a header kept when it says
    # the same, as the VM takes a minute to compile)
    uses = gen / "vm_uses.hpp"
    new = (gen / "vm_uses.hpp.new").read_text()
    (gen / "vm_uses.hpp.new").unlink()
    if not uses.exists() or uses.read_text() != new:
        uses.write_text(new)
    data = image.read_bytes()
    rows = ",\n".join(", ".join(str(b) for b in data[i:i + 24]) for i in range(0, len(data), 24))
    text = ("// SPDX-License-Identifier: MIT\n// the program's image (runtime/mcu/build.py --vm PROGRAM)\n#include <cstdint>\n"
            f"extern \"C\" alignas(4) const std::uint8_t snakehead_vm_image[] = {{\n{rows}\n}};\n"
            f"extern \"C\" const std::uint32_t snakehead_vm_image_size = {len(data)};\n")
    src = gen / "program_image.cpp"
    if not src.exists() or src.read_text() != text:
        src.write_text(text)
    return True


Job = tuple[list[str], pathlib.Path, pathlib.Path]   # (a compiler's command, the source, the object)


def vm_jobs(a: argparse.Namespace, cxx: list[str], vm_options: dict[str, str], gen: pathlib.Path, objdir: pathlib.Path) -> list[Job]:
    """--vm: the VM's sources, and the program's image."""
    jobs: list[Job] = []
    # (a source of its own size, whose parts link.ld places by its object's name)
    vm_flags = cxx + [f"-I{RUNTIME / 'vm'}", "-Wno-psabi", "-fno-lto"] + profiles.defines(vm_options, board=True)
    if a.program is not None:
        vm_flags.append("-DSNAKEHEAD_VM_PROGRAM")
        if a.vm_uses:
            # (its content in the flags: another program's is another object)
            digest = hashlib.sha1((gen / "vm_uses.hpp").read_bytes()).hexdigest()[:8]
            vm_flags += ["-DSNAKEHEAD_VM_USES=\"vm_uses.hpp\"", f"-DSNAKEHEAD_VM_USES_ID=0x{digest}"]
        jobs.append((cxx, gen / "program_image.cpp", objdir / "program_image.gen.o"))
    # (every board's port has snakehead_stack_left)
    vm_flags.append("-DSNAKEHEAD_VM_LINKED_STACK_LEFT")
    for src in (RUNTIME / "vm" / "vm.cpp", RUNTIME / "vm" / "linked.cpp", HERE / "vm_main.cpp"):
        jobs.append((vm_flags, src, objdir / (src.stem + ".vm.o")))
    return jobs


def program_jobs(a: argparse.Namespace, cxx: list[str], gen: pathlib.Path, objdir: pathlib.Path) -> list[Job]:
    """The program's C++: for speed, unless size comes first (the runtime is for size always)."""
    small = a.size == "small" or (a.size is None and any("\n// size: small" in f.read_text(encoding="utf-8") for f in gen.glob("*_main.cpp")))
    program_flags = [] if small or a.board == "posix" else ["-O2"]
    # (-Dmain in every source: the program's own main() is declared in a header that _main.cpp includes)
    return [(cxx + program_flags + ["-Dmain=snakehead_program_main"], src, objdir / (src.stem + ".gen.o")) for src in sorted(gen.glob("*.cpp"))]


def compile_jobs(a: argparse.Namespace, b: dict[str, Any], vm_options: dict[str, str], gen: pathlib.Path, objdir: pathlib.Path) -> list[Job]:
    """Every unit of the firmware: the board's C, the runtime's C++, and the VM or the program."""
    cflags: list[str] = b["cflags"]
    jobs: list[Job] = []
    for src in b["c_sources"]:
        jobs.append(([b["cc"]] + cflags, src, objdir / (src.stem + ".c.o")))
    # the size of int the program was compiled for (the option's or its project file's), which its C++ says
    said = None if a.vm else next(filter(None, (re.search(r"int_bits == (\d+)", f.read_text(encoding="utf-8"))
                                                for f in gen.glob("*_main.cpp"))), None)
    if said:
        cflags = cflags + [f"-DSNAKEHEAD_INT_BITS={said[1]}"]
    cxx = [b["cxx"]] + COMMON_CXX + cflags + b["cxxflags"] + [f"-I{gen}"] + (["-flto"] if a.lto else [])
    rt = sorted((RUNTIME / "src").glob("*.cpp")) + [
        RUNTIME / "src" / "gc" / "mini.cpp", b.get("port", HERE / "freertos" / "snakehead_freertos.cpp")]
    for src in rt:
        extra = b.get("port_flags" if src == b.get("port") else "gc_flags" if src.stem == "mini" else "", [])
        jobs.append((cxx + ["-Wno-psabi"] + extra, src, objdir / (src.stem + ".rt.o")))
    if not a.libstdcxx:
        jobs.append((cxx, HERE / "bare" / "libstdcxx.cpp", objdir / "libstdcxx.rt.o"))
    jobs += vm_jobs(a, cxx, vm_options, gen, objdir) if a.vm else program_jobs(a, cxx, gen, objdir)
    # (each object named by its command too: other flags, such as another profile, rebuild it)
    return [(cmd, src, obj.with_name(f"{obj.stem}-{hashlib.sha1(' '.join(cmd).encode()).hexdigest()[:8]}{obj.suffix}"))
            for cmd, src, obj in jobs]


def link(a: argparse.Namespace, b: dict[str, Any], out: pathlib.Path, objs: list[str]) -> pathlib.Path | None:
    """program.elf, or None where the linker failed (which is said)."""
    exe = out / "program.elf"
    # (the C compiler's driver links no C++ library, so a function that bare/libstdcxx.cpp lacks is an error here)
    cmd = ([b["cxx" if a.libstdcxx else "cc"]] + b["ldflags"] + (["-Os", "-flto=auto", "-fconserve-stack"] if a.lto else []) + [f"-Wl,-Map={out / 'program.map'}"] + objs
           + (["-lstdc++"] if a.libstdcxx and a.board == "ps1" else []) + b["libs"] + ["-o", str(exe)])
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode != 0:
        sys.stderr.write(r.stderr)
        return None
    return exe


def run_command(a: argparse.Namespace, out: pathlib.Path, exe: pathlib.Path, rom: pathlib.Path) -> list[str]:
    """What --run runs the built program with ([rom]: what an emulator takes)."""
    if a.board == "qemu-mps2":
        return ["qemu-system-arm", "-M", "mps2-an385", "-nographic", "-monitor", "none", "-serial", "stdio",
                "-semihosting-config", "enable=on,target=native", "-kernel", str(exe)]
    if a.board == "gba":
        return [str(gba_runner(out)), str(rom)]
    if a.board == "ps1":
        return ps1_command(out, rom)
    return [str(exe)]


def main() -> int:
    ap = argument_parser()
    a = ap.parse_args()
    check_options(a)
    vm_options = profiles.options(a)
    bare = a.board in BARE
    if not a.freertos and not bare:
        raise SystemExit("build.py: give FreeRTOS's kernel (FREERTOS_KERNEL_PATH or --freertos)")
    freertos = pathlib.Path(a.freertos or ".").resolve()
    if a.program is None and not a.vm:
        raise SystemExit("build.py: give a PROGRAM, or --vm (and a PROGRAM for the VM to run)")
    out = pathlib.Path(a.out or f"build-mcu-{a.board}{'-vm' if a.vm else ''}").resolve()
    gen = out / "gen"
    objdir = out / "obj"
    gen.mkdir(parents=True, exist_ok=True)
    objdir.mkdir(parents=True, exist_ok=True)

    options = int_mode(a)
    if not a.vm:
        if not emit_program(a, gen, options):
            return 1
    elif a.program is not None:
        if not emit_image(a, gen):
            return 1

    b = (bare_setup(a.board, a.arena, a.gc_measure, a.stats, a.vm, a.libstdcxx) if bare
         else board_setup(a.board, freertos, a.arena, a.gc_measure, a.cpu))
    # (docs/design/freeze.md: what a program that calls it needs of the runtime, and no other has)
    if not a.vm and any(re.search(r"\bheap::freeze\(", f.read_text(encoding="utf-8")) for f in gen.glob("*.cpp")):
        b["cflags"].append("-DSNAKEHEAD_GC_FREEZE")
    if a.gc_steps:
        b["cflags"].append("-DSNAKEHEAD_GC_MINI_STEPS")
    jobs = compile_jobs(a, b, vm_options, gen, objdir)
    with concurrent.futures.ThreadPoolExecutor(os.cpu_count()) as ex:
        errors = [e for e in ex.map(compile_one, jobs) if e]
    if errors:
        sys.stderr.write("\n".join(errors))
        return 1
    exe = link(a, b, out, [str(o) for _, _, o in jobs])
    if exe is None:
        return 1
    print(exe)
    if a.vm:
        print(f"vm: {a.profile} ({profiles.describe(vm_options)})", file=sys.stderr)
    rom = gba_image(exe) if a.board == "gba" else ps1_image(exe) if a.board == "ps1" else exe
    if a.board != "posix":
        size = shutil.which(str(b.get("prefix", "arm-none-eabi-")) + "size")
        if size:
            subprocess.run([size, str(exe)], stdout=sys.stderr)
    if not a.run:
        return 0
    return subprocess.run(run_command(a, out, exe, rom)).returncode


if __name__ == "__main__":
    sys.exit(main())
