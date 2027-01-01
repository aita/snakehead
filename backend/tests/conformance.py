# SPDX-License-Identifier: MIT
"""Every instruction that computes, on every type and on edge values, from the table alone.

For each op without effects, and each entry without effects whose operands are scalars, each type it takes (and each source
type, for a conversion) and each predicate, a function of one instruction is written and called
with every combination of edge values; a combination the interpreter finds undefined is left out.
A new entry of the table is tested with nothing written here.

    python tests/conformance.py [--backend wasm|c|x64]

`x64` may refuse an operation of a type; what it takes is tested with few registers, and with each edge value as a constant, too.
"""

from __future__ import annotations

import argparse
import itertools
import math
import tempfile
from pathlib import Path

import harness
import machine_code
from harness import Call, Program, full_table
from snkbe.bits import f32_round
from snkbe.interp import Interpreter
from snkbe.ir import Block, Function, Inst, Module, Operand, Value
from snkbe.layout import DataLayout, MirError
from snkbe.machine import Scalar, Undefined
from snkbe.parser import choices
from snkbe.printer import show_module
from snkbe.table import Arg, Class, Effect, InstDef, Op, Part, Table, bind, bindings, in_class
from snkbe.ty import F32, F64, I8, I16, I32, I64, PTR, Type, is_float, is_ptr, show_type
from snkbe.verify import verify

TYPES = [I8, I16, I32, I64, F32, F64, PTR]


def edges(t: Type) -> list[Scalar]:
    if is_float(t):
        out: list[Scalar] = []
        for x in [0.0, 0.5, 1.5, 2.5, 127.5, 128.0, 255.0, 256.0, 32768.0, 65535.5, 2.0**31, 2.0**32,
                  2.0**63, 2.0**64, 1e-40, 3e38, 1e300, math.inf]:  # fmt: skip
            x = f32_round(x) if t == F32 else x
            out += [x, -x]
        return [*out, math.nan]
    half = 1 << (t.bits - 1)
    return [0, 1, 2, 3, 7, t.bits - 1, half // 2, half - 1, -1, -2, -5, -half, -half + 1]


def sources(d: InstDef) -> list[Type | None]:
    if d.source is None:
        return [None]
    return [t for t in TYPES if in_class(t, d.source) and not is_ptr(t)]


def operand_types(d: InstDef, t: Type, source: Type | None) -> list[Type]:
    out: list[Type] = []
    for a in d.args:
        if a == Arg.SOURCE:
            assert source is not None
            out.append(source)
        else:
            out.append(I8 if a == Arg.COND else t)
    return out


def op_uses(op: Op) -> list[tuple[Inst, list[Type]]]:
    """An op of MIR on each choice of its generics whose operands are numbers."""
    out: list[tuple[Inst, list[Type]]] = []
    for generics in choices(op):
        inst = Inst(op.name, generics=generics)
        env = bindings(op, inst)
        types = [bind(p.type, env) for p in op.params]
        inst.results = [Value(f"r{i}", bind(t, env)) for i, t in enumerate(op.results)]
        if all(t in TYPES and not is_ptr(t) for t in types + [r.type for r in inst.results]):
            out.append((inst, types))
    return out


def programs(table: Table, d: InstDef) -> list[Program]:
    """One module for the entry, a function for each type and predicate."""
    module = Module(DataLayout(), [], [], [])
    wanted: dict[str, list[Type]] = {}
    for inst, types in op_uses(d.op) if d.op is not None else []:
        name = f"op{len(wanted)}"
        params = [Value(f"a{i}", t) for i, t in enumerate(types)]
        inst.args = list(params)
        body = [inst, Inst("ret", None, list(inst.results))]
        fn = Function(name, params, [r.type for r in inst.results], [Block("entry", [], body)], "export")
        module.functions.append(fn)
        wanted[name] = types
    verify(module, table)
    for t in TYPES:
        if d.of is None or not in_class(t, d.of) or is_ptr(t):
            continue
        for source in sources(d):
            for pred in d.preds or [""]:
                types = operand_types(d, t, source)
                name = "_".join(["op", show_type(t), show_type(source) if source else "", pred])
                params = [Value(f"a{i}", types[i]) for i in range(len(types))]
                results = [I8 if r == Arg.COND else t for r in d.results]
                made = [Value(f"r{i}", results[i]) for i in range(len(results))]
                args: list[Operand] = list(params)
                got: list[Operand] = list(made)
                body = [Inst(d.name, t, args, made, pred), Inst("ret", None, got)]
                fn = Function(name, params, results, [Block("entry", [], body)], "export")
                module.functions.append(fn)
                try:
                    verify(module, table)
                except MirError:  # the entry's rule: such as a widening to a narrower type
                    module.functions.pop()
                    continue
                wanted[name] = types
    calls: list[Call] = []
    want: list[str] = []
    it = Interpreter(module, table, {})
    for name in wanted:
        for values in itertools.product(*[edges(t) for t in wanted[name]]):
            try:
                got_values = it.run(name, list(values))
            except Undefined:
                continue
            calls.append(Call(name, list(values)))
            want.append(f"{name} = " + ", ".join([harness.show(v) for v in got_values]))
    text = show_module(module, table)
    step = 2000
    return [
        Program(f"{d.name.replace('::', '_')}_{k}", text, calls[k : k + step], want[k : k + step])
        for k in range(0, len(calls), step)
    ]


def tested(d: InstDef) -> bool:
    if d.op is not None:
        return d.op.effects.pure() and bool(op_uses(d.op))
    scalar = all(a in [Arg.T, Arg.SOURCE, Arg.COND] for a in d.args)
    return d.effect == Effect.PURE and scalar and Part.LAYOUT not in d.syntax and d.of != Class.PTR


def x64(work: list[Program], table: Table) -> int:
    counts, faults = machine_code.run_all(work, table)
    for f in faults:
        print(f)
    # (a table entry's programs differ in their calls, and may share a function)
    taken = {p.split(" ")[0].rsplit("_", 1)[0] for p, (took, _) in counts.items() if took}
    entries = {p.rsplit("_", 1)[0] for p in counts}
    print(f"x64: takes {len(taken)} of {len(entries)} operations, on at least one type; {len(faults)} faults")
    return len(faults)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--backend", choices=["wasm", "c", "x64"], action="append")
    opts = ap.parse_args()
    table = full_table()
    entries = [d for d in table.defs.values() if tested(d) and d.source != Class.PTR]
    work = [p for d in entries for p in programs(table, d)]
    bad = 0
    for backend in opts.backend or ["wasm", "c", "x64"]:
        if backend == "x64":
            bad += x64(work, table)
            continue
        with tempfile.TemporaryDirectory() as tmp:
            faults = harness.compare(backend, work, table, Path(tmp))
        for f in faults:
            print(f)
        bad += len(faults)
        wrong = {f.split(":")[0].rsplit("_", 1)[0] for f in faults}
        calls = sum(len(p.calls) for p in work)
        print(f"{backend}: {len(entries) - len(wrong)} of {len(entries)} operations, {calls} calls")
    if bad:
        raise SystemExit(1)


if __name__ == "__main__":
    main()


