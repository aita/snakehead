# SPDX-License-Identifier: MIT
"""The VM's bytecode through `snkpy` and MIR: the results are the VM's (and CPython's), on MIR's interpreter.

The functions of bench/vm_jit/typed.py and py_programs.py are compiled to an image by the compiler, run
by the VM, and translated; what each gives has to be the same in the general form and in the guarded one, and where each guard
is made to fail in turn. A table says what the passes take out.

    python tests/py_test.py [--table] [--snakehead PATH]
"""

from __future__ import annotations

import argparse
import re
import subprocess
import tempfile
import time
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import harness  # which puts the package on the path
from harness import HERE
from py_runtime import Runtime, load_image
from snkbe.expand import ERASE, EXPAND
from snkbe.interp import Host, Interpreter
from snkbe.ir import Module
from snkbe.machine import Machine, Scalar
from snkbe.params import PARAMS
from snkbe.passes import Pass, run_passes
from snkbe.ranges import Range, ranges
from snkbe.simplify import SIMPLIFY
from snkbe.table import Table, core_table
from snkbe.thread import THREAD
from snkbe.verify import verify
from snkpy import front
from snkpy.front import translate
from snkpy.image import Image
from snkpy.ops import extend

ROOT = HERE.parent.parent
COMPILER = ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"
TYPED = {"fib": [0, 1, 9], "float_loop": [0, 60], "int_loop": [0, 1, 80], "sieve": [2, 90], "matmul": [1, 6]}
TYPED |= {"words": [0, 30], "objects": [0, 12]}
OURS = {"grows": [0, 3, 40], "edge": [0, 3, 12], "signs": [0, 25], "counted": [5, 1 << 70], "down": [-2, 0, 20]}
OURS |= {"back": [0, 9, 1 << 40], "beyond": [0, 2, 3, -3, -4, 1 << 70], "by_zero": [3, 4, 9], "mean": [0, 20], "text": [0, 3, 14], "halves": [1, 4, 9], "largest": [1, 6]}
OURS |= {"refuses": [2, 5, 6], "largest": [0, 1, 6]}
FEW = {"sieve": [2], "matmul": [1], "words": [0, 30], "counted": [1 << 70]}
BIG = 2 << 40  # the word of 2^40


# not translated by this form (front.py) since the VM's image of version 36: a loop over a dict (`dict.walk` writes registers beside its result), and
# `s += t` of a str (APPEND, SHARE). The VM's units do them (unit.py; `backend/vm/test.py entries`)
NOT_YET = ["words", "text"]
for name in NOT_YET:
    TYPED.pop(name, None)
    OURS.pop(name, None)


def make_image(compiler: Path, folder: Path) -> tuple[bytes, list[str]]:
    """The programs in one file, and what the VM prints for each call."""
    both = ""
    for path in [ROOT / "bench" / "vm_jit" / "typed.py", HERE / "py_programs.py"]:
        text = path.read_text()
        both += text[text.index("def ") :].split("def timed(")[0]
    lines = ["def main() -> None:"]
    for name, inputs in (TYPED | OURS).items():
        for n in inputs:
            lines += ["    try:", f"        print({name}({n}))", "    except (IndexError, ValueError, ZeroDivisionError) as e:"]
            lines += ["        print(type(e).__name__)"]
    path = folder / "programs.py"
    path.write_text(both + "\n".join([*lines, "", "", "main()", ""]))
    subprocess.run([compiler, "build", "--vm", path, "-o", path.with_suffix(".shbc")], check=True, capture_output=True, timeout=100)
    done = subprocess.run([compiler, "run", path], capture_output=True, text=True, timeout=100)
    if done.returncode != 0:
        raise SystemExit(done.stderr[-2000:])
    return (folder / "programs.shbc").read_bytes(), done.stdout.splitlines()


def assumed(m: Module) -> dict[str, dict[str, Range]]:
    """Every int parameter small: what a version of a function behind a test at its entry may take."""
    small = Range(-BIG, BIG, 1)
    return {f.name: {p.name: small for p in f.params if p.type.lang == "py::int"} for f in m.functions if f.blocks}


def passes(known: dict[str, dict[str, Range]], spent: list[float]) -> list[Pass]:
    def timed(module: Module, table: Table) -> None:
        start = time.perf_counter()
        ranges(module, table, known)
        spent[0] += time.perf_counter() - start

    return [EXPAND, ERASE, THREAD, PARAMS, SIMPLIFY, Pass("ranges", timed, ["core-types"]), SIMPLIFY]


def run(m: Module, table: Table, image: Image, name: str, n: int, force: Host | None = None) -> tuple[str, int]:
    """What the call gives, as the VM prints it; and how many instructions ran."""
    rt = Runtime(image.constants, [len(image.classes[c].fields) if c in image.classes else 0 for c in image.classrefs], image.classrefs)
    hosts = rt.hosts()
    if force is not None:
        hosts["snk_force"] = force
    it = Interpreter(m, table, hosts)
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


def fail_in_turn(job: tuple[bytes, str, list[int], list[str], bool]) -> tuple[int, int]:
    """Each guard of the function made to fail, at the first, second or fifth time it is asked: the general
    form goes on from there, and the result is the same. How many guards; how many of the runs did fail."""
    data, name, inputs, want, direct = job
    image = load_image(data)
    table = core_table()
    extend(table)
    k = failed = 0
    # the general forms are the same each time
    rest = translate(image, table, [name], True, direct=direct)
    if not direct:
        run_passes(rest, table, passes({}, [0.0]))
    while True:
        m = translate(image, table, [name], True, (name, k), True, direct=direct)
        if m.function("snk_force") is None:
            return k, failed
        if direct:
            verify(m, table)
        else:
            run_passes(m, table, passes({}, [0.0]), True)
        have = [f.name for f in m.functions if f.blocks or f.linkage == "import" and f.conv == "c"]
        m.functions = [f for f in m.functions if f.name in have] + [f for f in rest.functions if f.name not in have]
        for i in range(len(inputs)):
            for turn in [1, 2, 5]:
                asked = [0]

                def force(_m: Machine, _a: list[Scalar], turn: int = turn, asked: list[int] = asked) -> list[Scalar]:
                    asked[0] += 1
                    return [1 if asked[0] == turn else 0]

                got, _ = run(m, table, image, name, inputs[i], force)
                failed += asked[0] >= turn
                if got != want[i]:
                    raise SystemExit(f"{name}({inputs[i]}): guard {k} fails, time {turn}: {got}, not {want[i]}")
        k += 1


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--table", action="store_true")
    ap.add_argument("--only", nargs="*", help="these functions alone")
    ap.add_argument("--snakehead", type=Path, default=COMPILER)
    opts = ap.parse_args()
    check_opcodes()
    check_apart()
    table = core_table()
    extend(table)
    with tempfile.TemporaryDirectory() as tmp:
        image_bytes, printed = make_image(opts.snakehead, Path(tmp))
    image = load_image(image_bytes)
    k = 0
    compared = 0
    jobs: list[tuple[bytes, str, list[int], list[str], bool]] = []
    for name, inputs in (TYPED | OURS).items():
        link = f"programs.{name}"
        want = printed[k : k + len(inputs)]
        k += len(inputs)
        if opts.only and name not in opts.only:
            continue
        row: list[str] = []
        for way in ["as it is", "general", "small", "guarded", "direct, general", "direct"]:
            m = translate(image, table, [link], way in ["guarded", "direct"], direct="direct" in way)
            spent = [0.0]
            if way == "as it is":
                run_passes(m, table, [EXPAND, ERASE, THREAD, SIMPLIFY], True)
            elif "direct" in way:
                verify(m, table)
            else:
                run_passes(m, table, passes(assumed(m) if way == "small" else {}, spent), True)
            steps = 0
            for i in range(len(inputs)):
                if way == "small" and abs(2 * inputs[i]) > BIG:
                    continue
                got, steps = run(m, table, image, link, inputs[i])
                compared += 1
                if got != want[i]:
                    raise SystemExit(f"{name}({inputs[i]}), {way}: {got}, not {want[i]}")
            main = m.function(link)
            assert main is not None
            insts = [i for b in main.blocks for i in b.insts]
            tests = sum(i.op == "brif" for i in insts)
            row.append(f"{len(insts):4} {tests:3} {steps:6} {spent[0] * 1e3:5.1f}")
        if opts.table:
            print(f"{name:10}", " | ".join(row))
        # (of the inputs, those that run long are left out)
        few = [i for i in range(len(inputs)) if inputs[i] in FEW.get(name, inputs)]
        for direct in [False, True]:
            jobs.append((image_bytes, link, [inputs[i] for i in few], [want[i] for i in few], direct))
    if opts.table:
        print("(as it is | general | general, its ints known to be small | guarded | directly in numbers, general | and guarded:")
        print(" instructions of the function, tests, instructions run for the last input, ms of `ranges`)")
    print(f"py: {len(jobs) // 2} functions, {compared} results the VM's")
    with ProcessPoolExecutor(4) as pool:
        done = list(pool.map(fail_in_turn, jobs))
    print(f"guards: {sum(n for n, _ in done)}, each made to fail in turn, {sum(f for _, f in done)} times: the same results")


if __name__ == "__main__":
    main()
