# SPDX-License-Identifier: MIT
"""Build a Snakehead program for a microcontroller board, with FreeRTOS and the mini collector.

    python runtime/mcu/build.py PROGRAM.py --board qemu-mps2 [-o DIR] [--run] [--arena BYTES]
    python runtime/mcu/build.py PROGRAM.py --board posix [-o DIR] [--run]
    python runtime/mcu/build.py --vm [PROGRAM.py] --board qemu-mps2 [-o DIR] [--run] [--profile P] [VM OPTIONS]

--vm builds the register VM (runtime/vm) instead of a program: the tethered REPL's device side on
the board's serial line (runtime/mcu/vm_main.cpp), which `snakehead repl --device CMD` drives;
with a PROGRAM, the program's image (`snakehead vm`) linked in as a constant, in flash, which the
VM runs. The VM's options are runtime/vm/profiles.py's (--profile mcu by default: the image read
in place, no caches, the dispatch loop in SRAM; mcu-fast: the image copied into RAM and
quickened).

`snakehead cpp` writes the program's C++; this compiles it with the runtime (runtime/src,
SNAKEHEAD_MCU on a microcontroller), the mini collector (src/gc/mini.cpp), FreeRTOS
(FREERTOS_KERNEL_PATH, or --freertos DIR) and the board's files (runtime/mcu/boards/BOARD), and
links one program. Boards:

- qemu-mps2: QEMU's mps2-an385 (Cortex-M3), RAM cut to the RP2040's 264 KiB; --run runs it under
  qemu-system-arm, the program's output on stdout and its exit status QEMU's.
- posix: FreeRTOS's POSIX port on this host (its tasks are threads; one runs at a time).
- The Pico (RP2040) builds with the Pico SDK's CMake: runtime/mcu/boards/pico/README.md.

docs/design/microcontroller.md.
"""

from __future__ import annotations

import argparse
import concurrent.futures
import hashlib
import os
import pathlib
import shutil
import subprocess
import sys

HERE = pathlib.Path(__file__).resolve().parent
RUNTIME = HERE.parent
ROOT = RUNTIME.parent

sys.path.insert(0, str(RUNTIME / "vm"))
import profiles  # noqa: E402 (runtime/vm/profiles.py: the VM's options)

COMMON_CXX = ["-std=c++20", "-ffp-contract=off", "-fno-exceptions", "-fno-rtti", "-DSNAKEHEAD_NO_MODULES",
              "-DSNAKEHEAD_GC_MINI"]


def board_setup(board: str, freertos: pathlib.Path, arena: int | None, measure: bool = False,
                cpu: str = "cortex-m3") -> dict[str, object]:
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
    raise SystemExit(f"build.py: no board {board!r} (qemu-mps2, posix)")


def kernel_sources(freertos: pathlib.Path) -> list[pathlib.Path]:
    return [freertos / f for f in ("tasks.c", "list.c", "queue.c")]


def newest_header() -> float:
    """The newest of the files a source may include: the runtime's headers, the VM's opcode
    list and its dynamic operations (an object older than one is compiled again)."""
    files = list((RUNTIME / "include").rglob("*.hpp")) + list((RUNTIME / "include").rglob("*.h"))
    files += [RUNTIME / "vm" / "vm.hpp", RUNTIME / "vm" / "opcodes.def", RUNTIME / "vm" / "dynamic.inc"]
    return max(f.stat().st_mtime for f in files if f.exists())


HEADERS = newest_header()


def compile_one(args: tuple[list[str], pathlib.Path, pathlib.Path]) -> str:
    cmd, src, obj = args
    if obj.exists() and obj.stat().st_mtime > max(src.stat().st_mtime, HEADERS):
        return ""
    r = subprocess.run(cmd + ["-c", str(src), "-o", str(obj)], capture_output=True, text=True)
    if r.returncode != 0:
        return f"{src}:\n{r.stderr}"
    return ""


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("program", nargs="?")
    ap.add_argument("--vm", action="store_true",
                    help="the register VM: its REPL, or with PROGRAM the program's image run by the VM (linked in, in flash)")
    ap.add_argument("--board", default="qemu-mps2")
    ap.add_argument("-o", "--out", default=None)
    ap.add_argument("--run", action="store_true")
    ap.add_argument("--arena", type=int, default=None, help="the collector's arena in bytes")
    ap.add_argument("--gc-measure", action="store_true",
                    help="build the collector's measurement of what moving objects would gain (docs/design/moving_gc.md)")
    ap.add_argument("--cpu", default="cortex-m3", choices=["cortex-m3", "cortex-m0plus"],
                    help="qemu-mps2's instruction set: cortex-m0plus builds for ARMv6-M, the RP2040's")
    ap.add_argument("--freertos", default=os.environ.get("FREERTOS_KERNEL_PATH"))
    ap.add_argument("--snakehead", default=str(ROOT / "_build" / "default" / "compiler" / "bin" / "main.exe"))
    profiles.add_arguments(ap, "mcu")
    a = ap.parse_args()
    vm_options = profiles.options(a)
    if not a.freertos:
        raise SystemExit("build.py: give FreeRTOS's kernel (FREERTOS_KERNEL_PATH or --freertos)")
    freertos = pathlib.Path(a.freertos).resolve()
    if a.program is None and not a.vm:
        raise SystemExit("build.py: give a PROGRAM, or --vm (and a PROGRAM for the VM to run)")
    out = pathlib.Path(a.out or f"build-mcu-{a.board}{'-vm' if a.vm else ''}").resolve()
    gen = out / "gen"
    objdir = out / "obj"
    gen.mkdir(parents=True, exist_ok=True)
    objdir.mkdir(parents=True, exist_ok=True)

    vm_program = a.vm and a.program is not None
    if not a.vm:
        program = pathlib.Path(a.program).resolve()
        r = subprocess.run([a.snakehead, "cpp", str(program), "-o", str(gen)], capture_output=True, text=True)
        if r.returncode != 0:
            sys.stderr.write(r.stderr)
            return 1
    elif vm_program:
        # the program's image, as a constant the firmware links in (in flash): vm_main.cpp runs it
        program = pathlib.Path(a.program).resolve()
        image = gen / "program.shbc"
        r = subprocess.run([a.snakehead, "vm", str(program), "-o", str(image)], capture_output=True, text=True)
        if r.returncode != 0:
            sys.stderr.write(r.stderr)
            return 1
        data = image.read_bytes()
        rows = ",\n".join(", ".join(str(b) for b in data[i:i + 24]) for i in range(0, len(data), 24))
        text = ("// SPDX-License-Identifier: MIT\n// the program's image (runtime/mcu/build.py --vm PROGRAM)\n#include <cstdint>\n"
                f"extern \"C\" alignas(4) const std::uint8_t snakehead_vm_image[] = {{\n{rows}\n}};\n"
                f"extern \"C\" const std::uint32_t snakehead_vm_image_size = {len(data)};\n")
        src = gen / "program_image.cpp"
        if not src.exists() or src.read_text() != text:
            src.write_text(text)

    b = board_setup(a.board, freertos, a.arena, a.gc_measure, a.cpu)
    cflags: list[str] = b["cflags"]  # type: ignore[assignment]
    jobs: list[tuple[list[str], pathlib.Path, pathlib.Path]] = []
    for src in b["c_sources"]:  # type: ignore[attr-defined]
        jobs.append(([b["cc"]] + cflags, src, objdir / (src.stem + ".c.o")))  # type: ignore[list-item, operator]
    for src in sorted((RUNTIME / "src" / "core").glob("*.c")):   # the runtime's C core
        jobs.append(([b["cc"], "-std=c11", "-ffp-contract=off"] + cflags, src, objdir / (src.stem + ".core.o")))  # type: ignore[list-item, operator]
    cxx = [b["cxx"]] + COMMON_CXX + cflags + b["cxxflags"] + [f"-I{gen}"]  # type: ignore[operator, list-item]
    rt = sorted((RUNTIME / "src").glob("*.cpp")) + [RUNTIME / "src" / "gc" / "mini.cpp", HERE / "freertos" / "snakehead_freertos.cpp"]
    for src in rt:
        jobs.append((cxx + ["-Wno-psabi"], src, objdir / (src.stem + ".rt.o")))
    if a.vm:
        vm_flags = cxx + [f"-I{RUNTIME / 'vm'}", "-Wno-psabi"] + profiles.defines(vm_options, board=True)
        if vm_program:
            vm_flags.append("-DSNAKEHEAD_VM_PROGRAM")
            jobs.append((cxx, gen / "program_image.cpp", objdir / "program_image.gen.o"))
        for src in (RUNTIME / "vm" / "vm.cpp", HERE / "vm_main.cpp"):
            jobs.append((vm_flags, src, objdir / (src.stem + ".vm.o")))
    for src in sorted(gen.glob("*.cpp")) if not a.vm else []:
        extra = ["-Dmain=snakehead_program_main"] if src.name.endswith("_main.cpp") else []
        jobs.append((cxx + extra, src, objdir / (src.stem + ".gen.o")))
    # (each object named by its command too: other flags, such as another profile, rebuild it)
    jobs = [(cmd, src, obj.with_name(f"{obj.stem}-{hashlib.sha1(' '.join(cmd).encode()).hexdigest()[:8]}{obj.suffix}"))
            for cmd, src, obj in jobs]
    with concurrent.futures.ThreadPoolExecutor(os.cpu_count()) as ex:
        errors = [e for e in ex.map(compile_one, jobs) if e]
    if errors:
        sys.stderr.write("\n".join(errors))
        return 1
    exe = out / "program.elf"
    objs = [str(o) for _, _, o in jobs]
    r = subprocess.run([b["cxx"]] + b["ldflags"] + objs + b["libs"] + ["-o", str(exe)],  # type: ignore[operator]
                       capture_output=True, text=True)
    if r.returncode != 0:
        sys.stderr.write(r.stderr)
        return 1
    print(exe)
    if a.vm:
        print(f"vm: {a.profile} ({profiles.describe(vm_options)})", file=sys.stderr)
    if a.board == "qemu-mps2":
        size = shutil.which("arm-none-eabi-size")
        if size:
            subprocess.run([size, str(exe)], stdout=sys.stderr)
    if not a.run:
        return 0
    if a.board == "qemu-mps2":
        cmd = ["qemu-system-arm", "-M", "mps2-an385", "-nographic", "-monitor", "none", "-serial", "stdio",
               "-semihosting-config", "enable=on,target=native", "-kernel", str(exe)]
    else:
        cmd = [str(exe)]
    return subprocess.run(cmd).returncode


if __name__ == "__main__":
    sys.exit(main())
