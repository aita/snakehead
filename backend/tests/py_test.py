# SPDX-License-Identifier: MIT
"""The VM's bytecode through `snkpy` and MIR: the results are the VM's (and CPython's), on MIR's interpreter.

The functions of bench/vm_jit/typed.py and py_programs.py are compiled to an image by the compiler, run
by the VM, and translated; what each gives has to be the same however MIR's passes are put together. Then a
table says what the passes do: before the ops are expanded, or after.

    python tests/py_test.py [--table] [--snakehead PATH]
"""

from __future__ import annotations

import argparse
import re
import subprocess
import tempfile
import time
from pathlib import Path

import harness  # which puts the package on the path
from harness import HERE
from py_runtime import Runtime
from snkbe.expand import ERASE, EXPAND
from snkbe.interp import Interpreter
from snkbe.ir import Module
from snkbe.passes import Pass, run_passes
from snkbe.ranges import ranges
from snkbe.simplify import SIMPLIFY
from snkbe.table import Range, Table, core_table
from snkpy import front
from snkpy.front import translate
from snkpy.image import Image, read_image
from snkpy.ops import extend

ROOT = HERE.parent.parent
COMPILER = ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"
TYPED = {"fib": [0, 1, 9], "float_loop": [0, 60], "int_loop": [0, 1, 80], "sieve": [2, 90], "matmul": [1, 6]}
TYPED |= {"words": [0, 30], "objects": [0, 12]}
OURS = {"grows": [0, 3, 40], "edge": [0, 3, 12], "signs": [0, 25], "counted": [5, 1 << 70], "down": [-2, 0, 20]}
OURS |= {"back": [0, 9, 1 << 40], "beyond": [0, 2, 3, -3, -4, 1 << 70], "by_zero": [3, 4, 9], "mean": [0, 20]}
BIG = 2 << 40  # the word of 2^40


def make_image(compiler: Path, folder: Path) -> tuple[Image, list[str]]:
    """The programs in one file, and what the VM prints for each call."""
    both = ""
    for path in [ROOT / "bench" / "vm_jit" / "typed.py", HERE / "py_programs.py"]:
        text = path.read_text()
        both += text[text.index("def ") :].split("def timed(")[0]
    lines = ["def main() -> None:"]
    for name, inputs in (TYPED | OURS).items():
        for n in inputs:
            lines += ["    try:", f"        print({name}({n}))", "    except (IndexError, ZeroDivisionError) as e:"]
            lines += ["        print(type(e).__name__)"]
    path = folder / "programs.py"
    path.write_text(both + "\n".join([*lines, "", "", "main()", ""]))
    done = subprocess.run([compiler, "vm", path, "--run"], capture_output=True, text=True, timeout=100)
    image = read_image((folder / "programs.shbc").read_bytes())
    if done.returncode != 0:
        raise SystemExit(done.stderr[-2000:])
    return image, done.stdout.splitlines()


def assumed(m: Module) -> dict[str, dict[str, Range]]:
    """Every int parameter small: what a version of a function behind a test at its entry may take."""
    small = Range(-BIG, BIG, 1)
    return {f.name: {p.name: small for p in f.params if p.type.lang == "py::int"} for f in m.functions if f.blocks}


def ways(known: dict[str, dict[str, Range]], spent: list[float]) -> dict[str, list[Pass]]:
    def timed(module: Module, table: Table) -> None:
        start = time.perf_counter()
        ranges(module, table, known)
        spent[0] += time.perf_counter() - start

    r = Pass("ranges", timed)
    low = [EXPAND, ERASE, SIMPLIFY]
    return {"none": low, "before": [r, *low], "after": [*low, r, SIMPLIFY], "both": [r, *low, r, SIMPLIFY]}


def run(m: Module, table: Table, image: Image, name: str, n: int) -> tuple[str, int]:
    """What the call gives, as the VM prints it; and how many instructions ran."""
    rt = Runtime(image.constants, [len(image.classes[c].fields) if c in image.classes else 0 for c in image.classrefs])
    it = Interpreter(m, table, rt.hosts())
    fuel = it.fuel
    value, raised = it.run(name, [rt.word(n)])
    shown = rt.raised if raised else repr(value) if isinstance(value, float) else str(rt.number(value))
    return shown, fuel - it.fuel


def check_opcodes() -> None:
    text = re.sub(r"/\*.*?\*/", "", (ROOT / "runtime/vm/opcodes.def").read_text(), flags=re.S)
    names = re.findall(r"\bOP\((\w+)\)", text)
    for name, number in vars(front).items():
        if name in names and names[number] != name:
            raise SystemExit(f"front.py: {name} is {names.index(name)}, not {number}")


def check_apart() -> None:
    """The core knows nothing of the extension."""
    for path in (HERE.parent / "snkbe").rglob("*.py"):
        if "snkpy" in path.read_text() or "py::" in re.sub(r'""".*?"""|#.*', "", path.read_text(), flags=re.S):
            raise SystemExit(f"{path} speaks of Python's operations")


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--table", action="store_true")
    ap.add_argument("--snakehead", type=Path, default=COMPILER)
    opts = ap.parse_args()
    check_opcodes()
    check_apart()
    table = core_table()
    extend(table)
    with tempfile.TemporaryDirectory() as tmp:
        image, printed = make_image(opts.snakehead, Path(tmp))
    k = 0
    compared = 0
    for name, inputs in (TYPED | OURS).items():
        link = f"programs.{name}"
        for small in [False, True]:
            row: list[str] = []
            for way in ["none", "before", "after", "both"]:
                m = translate(image, table, [link])
                spent = [0.0]
                run_passes(m, table, ways(assumed(m) if small else {}, spent)[way], True)
                steps = 0
                for i in range(len(inputs)):
                    if small and abs(2 * inputs[i]) > BIG:
                        continue
                    got, steps = run(m, table, image, link, inputs[i])
                    compared += 1
                    if got != printed[k + i]:
                        raise SystemExit(f"{name}({inputs[i]}), {way}, {small}: {got}, not {printed[k + i]}")
                insts = [i for f in m.functions if f.name == link for b in f.blocks for i in b.insts]
                calls = sum(i.callee.startswith("snk_int") for i in insts)
                row.append(f"{len(insts):4} {calls:3} {steps:6} {spent[0] * 1e3:5.1f}")
            if opts.table:
                print(f"{name:10} {'small' if small else '':5}", " | ".join(row))
        k += len(inputs)
    if opts.table:
        print("(each way: instructions, calls for large ints, instructions run, ms of `ranges`;")
        print(" none | before ops are expanded | after | both)")
    print(f"py: {len(TYPED | OURS)} functions, {compared} results the VM's")


if __name__ == "__main__":
    main()
