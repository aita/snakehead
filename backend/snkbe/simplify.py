# SPDX-License-Identifier: MIT
"""Works out what is constant, and takes out what nobody uses. It names no instruction but the branches.

Requires `core-types`; keeps every property. Whether an instruction may be worked out, and what it
then gives, is its entry's effect and meaning, the ones the interpreter runs: a new entry is folded
with nothing written here. What would be undefined is left where it is.
"""

from __future__ import annotations

from snkbe.cfg import drop_unreached
from snkbe.ir import Copier, FloatConst, Function, Inst, IntConst, Module, Operand, Value
from snkbe.machine import Machine, Scalar, Undefined
from snkbe.passes import Pass
from snkbe.table import Effect, Table, effects_of
from snkbe.ty import is_float, is_int


def fold(machine: Machine, table: Table, inst: Inst) -> list[Operand] | None:
    """The results, if all operands are numbers and it does nothing else."""
    d = table.get(inst.op)
    meaning = d.meaning
    if d.effect != Effect.PURE or meaning is None or not inst.args:
        return None
    args: list[Scalar] = []
    for a in inst.args:
        if isinstance(a, IntConst) and is_int(a.type):
            args.append(a.value)
        elif isinstance(a, FloatConst):
            args.append(a.value)
        else:
            return None
    try:
        got = meaning(machine, inst, args)
    except Undefined:
        return None
    out: list[Operand] = []
    for i in range(len(got)):
        v = got[i]
        t = inst.results[i].type
        if isinstance(v, int) and is_int(t):
            out.append(IntConst(t, v))
        elif isinstance(v, float) and is_float(t):
            out.append(FloatConst(t, v))
        else:
            return None
    return out


def constants(fn: Function, machine: Machine, table: Table) -> None:
    known = Copier()  # the results that were worked out; a value is above its uses, so one walk is enough
    for b in fn.blocks:
        kept: list[Inst] = []
        for old in b.insts:
            inst = known.inst(old) if known.values else old
            got = fold(machine, table, inst)
            if got is not None:
                for i in range(len(got)):
                    known.values[inst.results[i].name] = got[i]
                continue
            on = inst.args[0] if inst.args else None
            choose = table.get(inst.op).choose
            if len(inst.targets) > 1 and choose is not None and isinstance(on, IntConst):
                inst = Inst("br", targets=[inst.targets[choose(inst, [on.value])]], line=inst.line)
            kept.append(inst)
        b.insts = kept


def unused(fn: Function, module: Module, table: Table) -> None:
    """A walk up, so that what only fed something unused goes with it (around a loop it stays)."""
    used: dict[str, bool] = {}
    for b in fn.blocks:
        for t in b.insts[-1].targets:
            note(used, t.args)
    for b in reversed(fn.blocks):
        kept: list[Inst] = []
        for inst in reversed(b.insts):
            if inst.results and not any(r.name in used for r in inst.results):
                effects = effects_of(table, module, inst)
                if not effects.writes and not effects.flags:
                    continue
            note(used, inst.args)
            kept.append(inst)
        b.insts = list(reversed(kept))


def note(used: dict[str, bool], args: list[Operand]) -> None:
    for a in args:
        if isinstance(a, Value):
            used[a.name] = True


def run(module: Module, table: Table) -> None:
    machine = Machine(module.layouts())
    for fn in module.functions:
        if fn.blocks:
            constants(fn, machine, table)
            drop_unreached(fn)
            unused(fn, module, table)


SIMPLIFY = Pass("simplify", run, ["core-types"], [])
