# SPDX-License-Identifier: MIT
"""What the tests share: running a module's calls on the interpreter and on each backend, with the
outcome written the same way everywhere, line by line, so that outcomes are compared as text.

A line is `out X` (the program's own output), `$f = X, Y` (what a call returned) or `trap`, after
which nothing more runs. A float is its bits as a double, or `nan`.
"""

from __future__ import annotations

import json
import struct
import subprocess
import sys
from dataclasses import dataclass, field
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))

from snkbe.interp import Host, Interpreter
from snkbe.ir import Module
from snkbe.machine import Machine, Ptr, Scalar, Trap
from snkbe.parser import parse
from snkbe.table import Table
from snkbe.ty import DATA, is_float
from snkbe.wasm.module import Options, write_wasm

# the interpreter has no stack to run out of; random programs recurse with large frames
DEEP = Options(stack=1 << 25)


@dataclass
class Call:
    name: str
    args: list[Scalar]


@dataclass
class Program:
    id: str
    text: str
    calls: list[Call]
    want: list[str] = field(default_factory=list)


def show(v: Scalar) -> str:
    if isinstance(v, Ptr):
        return "pointer"
    if isinstance(v, float):
        return "nan" if v != v else "f" + struct.pack(">d", v).hex()
    return str(v)


def host_functions(lines: list[str]) -> dict[str, Host]:
    def out(m: Machine, a: list[Scalar]) -> list[Scalar]:
        lines.append("out " + show(a[0]))
        return []

    def alloc(m: Machine, a: list[Scalar]) -> list[Scalar]:
        assert isinstance(a[0], int)
        return [m.allocate("a heap block", DATA, a[0], 16, True)]

    def free(m: Machine, a: list[Scalar]) -> list[Scalar]:
        assert isinstance(a[0], Ptr)
        m.release(a[0])
        return []

    def shade(m: Machine, a: list[Scalar]) -> list[Scalar]:
        lines.append("shade")
        return []

    def add_big(m: Machine, a: list[Scalar]) -> list[Scalar]:
        assert isinstance(a[0], int) and isinstance(a[1], int)
        return [(a[0] + a[1] + (1 << 63)) % (1 << 64) - (1 << 63)]

    return {
        "out_i64": out,
        "out_f64": out,
        "alloc": alloc,
        "free": free,
        "snk_gc_shade": shade,
        "snk_int_add_big": add_big,
    }


def interpret(module: Module, table: Table, calls: list[Call], fuel: int = 3_000_000) -> list[str]:
    """The reference outcome; `Undefined` comes out."""
    lines: list[str] = []
    it = Interpreter(module, table, host_functions(lines))
    it.fuel = fuel
    for c in calls:
        try:
            got = it.run(c.name, c.args)
        except Trap:
            lines.append("trap")
            break
        lines.append(f"{c.name} = " + ", ".join([show(v) for v in got]))
    return lines


def manifest_runs(module: Module, calls: list[Call]) -> list[list[object]]:
    runs: list[list[object]] = []
    for c in calls:
        fn = module.function(c.name)
        assert fn is not None
        kinds = []
        for types in [[p.type for p in fn.params], fn.results]:
            kinds.append([("f" if is_float(t) else "i") + str(t.bits or 32) for t in types])
        runs.append([c.name, kinds[0], kinds[1], [show(a) for a in c.args]])
    return runs


def run_node(folder: Path, entries: list[dict[str, object]]) -> dict[str, list[str]]:
    """Each module's outcome; an engine's refusal is a line `error ...`."""
    path = folder / "manifest.json"
    path.write_text(json.dumps(entries))
    done = subprocess.run(
        ["node", str(HERE / "run.mjs"), str(path)], capture_output=True, text=True, timeout=300
    )
    if done.returncode != 0:
        raise SystemExit(done.stderr)
    out: dict[str, list[str]] = {}
    for line in done.stdout.splitlines():
        got = json.loads(line)
        lines = ["trap" if x.startswith("trap unreachable") else x for x in got["lines"]]
        if got["error"]:
            lines.append("error " + got["error"])
        out[got["id"]] = lines
    return out


def compare(backend: str, programs: list[Program], table: Table, folder: Path) -> list[str]:
    """What differs from the outcomes wanted, program by program."""
    if backend == "wasm":
        got = compile_wasm(programs, table, folder)
    else:
        got = compile_c(programs, table, folder)
    out: list[str] = []
    for p in programs:
        have = got.get(p.id, ["error: not run"])
        if have == p.want:
            continue
        k = 0
        while k < min(len(have), len(p.want)) and have[k] == p.want[k]:
            k += 1
        a = p.want[k] if k < len(p.want) else "nothing"
        b = have[k] if k < len(have) else "nothing"
        out.append(f"{p.id}: {backend}: line {k + 1}: the interpreter has '{a}', it has '{b}'")
    return out


def compile_wasm(programs: list[Program], table: Table, folder: Path) -> dict[str, list[str]]:
    entries: list[dict[str, object]] = []
    for p in programs:
        module = parse(p.text, table)
        runs = manifest_runs(module, p.calls)
        (folder / f"{p.id}.wasm").write_bytes(write_wasm(module, table, DEEP, check=True).data)
        entries.append({"id": p.id, "files": [f"{p.id}.wasm"], "runs": runs})
    return run_node(folder, entries)


def compile_c(programs: list[Program], table: Table, folder: Path) -> dict[str, list[str]]:
    raise SystemExit("no C backend yet")
