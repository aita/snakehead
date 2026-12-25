# SPDX-License-Identifier: MIT
"""The microcontroller boards still build: a program compiled and linked for each.

    python tests/mcu_build_test.py [--snakehead EXE] [--board BOARD]...

- gba, compiled and on the VM, and compiled with an int of 64 and of 32 bits, and how large print("hi")
  is: needs arm-none-eabi-g++ with newlib
  and libstdc++ (Ubuntu: gcc-arm-none-eabi libnewlib-arm-none-eabi libstdc++-arm-none-eabi-newlib).
- ps1, with an int of any size and of 32 bits: needs mipsel-none-elf-g++ (runtime/mcu/boards/ps1/toolchain.sh).
- qemu-mps2, the VM, for the Cortex-M3 and for ARMv6-M: also needs FreeRTOS's kernel
  (FREERTOS_KERNEL_PATH).

A board whose toolchain is not found is skipped with a message; with none found the test passes,
saying that it built nothing. RUN is then run in the GBA's emulator, compiled and on the VM, where
libmgba's headers are here; runtime/mcu/check.py runs any program so.
"""
from __future__ import annotations

import argparse
import concurrent.futures
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PROGRAM = '''class Node:
    def __init__(self, value: int, next: "Node | None") -> None:
        self.value = value
        self.next = next


def total(n: int) -> int:
    head: Node | None = None
    for i in range(n):
        head = Node(i, head)
    t = 0
    while head is not None:
        t += head.value
        head = head.next
    return t


def main() -> None:
    words = {"a": 1.5, "b": 2.25}
    print(total(10), sorted(words), f"{words['a']:.2f}")
    try:
        print([1, 2][total(3)])
    except IndexError as e:
        print("IndexError:", e)


if __name__ == "__main__":
    main()
'''
SMALLEST = ["--size", "small", "--stats"]   # of HI, whose size has a limit: 44 KB when this was written, 78 before
HI = 'def main() -> None:\n    print("hi")\n\n\nif __name__ == "__main__":\n    main()\n'
HI_LIMIT = 50 * 1024   # one reference from the runtime's start can link all of dynamic code or of the exceptions' texts
RUN = "tests/cases/exception_args_kinds.py"   # what a program raises links the code of its text
BUILDS: list[tuple[str, str, list[str]]] = [
    ("gba", "arm-none-eabi-g++", []),
    ("gba", "arm-none-eabi-g++", ["--int", "64"]),
    ("gba", "arm-none-eabi-g++", ["--int", "native", "--size", "small"]),
    ("gba", "arm-none-eabi-g++", ["--vm"]),
    ("gba", "arm-none-eabi-g++", SMALLEST),
    ("ps1", "mipsel-none-elf-g++", []),
    ("ps1", "mipsel-none-elf-g++", ["--int", "native"]),
    ("qemu-mps2", "arm-none-eabi-g++", ["--vm", "--whole-vm"]),
    ("qemu-mps2", "arm-none-eabi-g++", ["--cpu", "cortex-m0plus"]),
]


def missing(board: str, compiler: str) -> str | None:
    """What the board's build needs and this machine lacks."""
    if shutil.which(compiler) is None:
        return f"no {compiler} on PATH"
    r = subprocess.run([compiler, "-x", "c++", "-std=c++20", "-fsyntax-only", "-"], input="#include <string>\n", capture_output=True, text=True)
    if r.returncode != 0:
        return f"{compiler} has no C++ library"
    if board == "qemu-mps2" and not os.environ.get("FREERTOS_KERNEL_PATH"):
        return "FREERTOS_KERNEL_PATH is not set"
    return None


def has_mgba() -> bool:
    r = subprocess.run(["cc", "-fsyntax-only", "-x", "c", "-"], input="#include <mgba/core/core.h>\n", capture_output=True, text=True)
    return r.returncode == 0


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--snakehead", default=str(ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"))
    ap.add_argument("--board", action="append", help="only this board (again for more)")
    a = ap.parse_args()
    built = failed = 0
    with tempfile.TemporaryDirectory() as tmp:
        program = Path(tmp) / "program.py"
        program.write_text(PROGRAM, encoding="utf-8")

        hi = Path(tmp) / "hi.py"
        hi.write_text(HI, encoding="utf-8")

        def build(i: int, board: str, options: list[str]) -> subprocess.CompletedProcess[str]:
            cmd = [sys.executable, str(ROOT / "runtime" / "mcu" / "build.py"), str(hi if options is SMALLEST else program), "--board", board,
                   "--snakehead", a.snakehead, "-o", str(Path(tmp) / str(i)), *options]
            return subprocess.run(cmd, capture_output=True, text=True)

        wanted = []
        for board, compiler, options in BUILDS:
            if a.board and board not in a.board:
                continue
            name = " ".join([board, *options])
            why = missing(board, compiler)
            if why is None:
                wanted.append((name, board, options))
            else:
                print(f"skip {name}: {why}")
        # (build.py compiles on every core itself)
        with concurrent.futures.ThreadPoolExecutor(2) as ex:
            for (name, _, options), r in zip(wanted, ex.map(lambda w: build(w[0], w[1][1], w[1][2]), enumerate(wanted))):
                built += 1
                if r.returncode == 0 and options is SMALLEST:
                    text, data = (int(x) for x in r.stderr.strip().splitlines()[-1].split()[:2])
                    if text + data > HI_LIMIT:
                        failed += 1
                        print(f'FAIL {name}: print("hi") takes {text + data} bytes of code and constants, more than {HI_LIMIT}')
                        continue
                if r.returncode == 0:
                    print(f"ok   {name}")
                    continue
                failed += 1
                errors = [line for line in r.stderr.splitlines() if "error" in line or "undefined" in line]
                print(f"FAIL {name}\n" + "\n".join(errors[:8] or r.stderr.splitlines()[-8:]))
        if any(board == "gba" for _, board, _ in wanted):
            if not has_mgba():
                print("skip running on gba: no libmgba here")
            else:
                for vm in ([], ["--vm"]):
                    cmd = [sys.executable, str(ROOT / "runtime" / "mcu" / "check.py"), "--board", "gba", "-j", "1", "--timeout", "900",
                           "-o", str(Path(tmp) / "run"), *vm, str(ROOT / RUN), "--", "--snakehead", a.snakehead]
                    r = subprocess.run(cmd, capture_output=True, text=True)
                    built += 1
                    failed += r.returncode != 0
                    print(f"{'ok  ' if r.returncode == 0 else 'FAIL'} {' '.join(['run on gba', *vm])}: {RUN}")
                    if r.returncode != 0:
                        print((r.stdout + r.stderr)[-2000:])
    print("nothing built: no board's toolchain here" if built == 0 else "ALL OK" if failed == 0 else f"{failed} of {built} failed")
    return 0 if failed == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
