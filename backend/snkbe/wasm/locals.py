# SPDX-License-Identifier: MIT
"""Which values a WebAssembly function keeps in locals, and which local each gets.

Requires a verified function whose instructions are legal for the target. `Plan` decides:
- `inline`: a value used once, in the block that makes it, by an instruction that may take it
  from the stack: it is computed where it is used and gets no local. A load is one only if
  nothing between writes;
- `dead`: an instruction without an effect whose results nothing uses is not written at all;
- `local`: the local of every other value. Two values share one where their lives do not overlap:
  the blocks are walked in an order that has dominators first, so every value alive where another
  is made already has its local. (On SSA form this greedy walk needs no more locals of a type than
  there are values of it alive at once.)
"""

from __future__ import annotations

from dataclasses import dataclass, field

from snkbe.cfg import Cfg
from snkbe.ir import Function, Inst, Operand, Value
from snkbe.table import Effect, Table
from snkbe.wasm.encode import value_type

# instructions written with their operands repeated: they take them from locals and constants
REPEATS = ["add.ovf", "sub.ovf", "mul.ovf", "add.ovfu", "sub.ovfu", "mul.ovfu"]
# how deep computed-in-place operands nest, which bounds the writer's recursion
DEEPEST = 60


@dataclass
class Plan:
    fn: Function
    cfg: Cfg
    uses: dict[str, int] = field(default_factory=dict)
    inline: dict[str, Inst] = field(default_factory=dict)
    slots: dict[str, Inst] = field(default_factory=dict)  # a slot's address is written anew
    dead: dict[str, bool] = field(default_factory=dict)  # by the first result's name
    local: dict[str, int] = field(default_factory=dict)
    types: list[int] = field(default_factory=list)  # the locals past the parameters

    def values(self, o: Operand) -> list[Value]:
        """The values in locals that writing an operand reads."""
        if not isinstance(o, Value) or o.name in self.slots:
            return []
        if o.name not in self.inline:
            return [o]
        out: list[Value] = []
        for a in self.inline[o.name].args:
            out.extend(self.values(a))
        return out

    def reads(self, inst: Inst) -> list[Value]:
        out: list[Value] = []
        for a in inst.args:
            out.extend(self.values(a))
        for t in inst.targets:
            for a in t.args:
                out.extend(self.values(a))
        return out

    def skipped(self, inst: Inst) -> bool:
        """Whether the instruction is not written where it stands."""
        if not inst.results:
            return False
        name = inst.results[0].name
        return name in self.dead or name in self.inline or name in self.slots


def operands(inst: Inst) -> list[Operand]:
    out = list(inst.args)
    for t in inst.targets:
        out.extend(t.args)
    return out


def make_plan(fn: Function, cfg: Cfg, table: Table) -> Plan:
    plan = Plan(fn, cfg)
    count_uses(plan, table)
    for i in cfg.order:
        choose_inline(plan, table, fn.blocks[i].insts)
    allocate(plan)
    return plan


def count_uses(plan: Plan, table: Table) -> None:
    fn, uses = plan.fn, plan.uses
    makers: dict[str, Inst] = {}
    for i in plan.cfg.order:
        for inst in fn.blocks[i].insts:
            for r in inst.results:
                makers[r.name] = inst
                uses[r.name] = uses.get(r.name, 0)
            if inst.op == "slot":
                plan.slots[inst.results[0].name] = inst
            for o in operands(inst):
                if isinstance(o, Value):
                    uses[o.name] = uses.get(o.name, 0) + 1
    work = sorted(makers)
    while work:
        name = work.pop()
        inst = makers[name]
        effect = table.defs[inst.op].effect
        first = inst.results[0].name
        if first in plan.dead or effect not in [Effect.PURE, Effect.READ]:
            continue
        if any(uses[r.name] > 0 for r in inst.results):
            continue
        plan.dead[first] = True
        for o in inst.args:
            if isinstance(o, Value):
                uses[o.name] -= 1
                if o.name in makers:
                    work.append(o.name)


def choose_inline(plan: Plan, table: Table, insts: list[Inst]) -> None:
    made: dict[str, int] = {}
    for i in range(len(insts)):
        for r in insts[i].results:
            made[r.name] = i
    # writes before each instruction, so a range is asked for its writes at once
    writes = [0]
    for inst in insts:
        writes.append(writes[-1] + (1 if table.defs[inst.op].effect == Effect.WRITE else 0))
    place = [i for i in range(len(insts))]  # where an instruction's work is really done
    height = [0] * len(insts)
    for i in range(len(insts) - 1, -1, -1):
        inst = insts[i]
        if inst.op in REPEATS or (inst.results and inst.results[0].name in plan.dead):
            continue
        for o in operands(inst):
            if not isinstance(o, Value) or o.name not in made or plan.uses[o.name] != 1:
                continue
            k = made[o.name]
            maker = insts[k]
            effect = table.defs[maker.op].effect
            if len(maker.results) != 1 or o.name in plan.slots or height[i] >= DEEPEST:
                continue
            still = writes[place[i]] == writes[k + 1]
            if effect == Effect.PURE or (effect == Effect.READ and still):
                plan.inline[o.name] = maker
                place[k] = place[i]
                height[k] = height[i] + 1


def liveness(plan: Plan) -> list[set[str]]:
    """The values in locals alive at each block's start, its parameters left out."""
    fn, cfg = plan.fn, plan.cfg
    gen: list[set[str]] = [set() for _ in fn.blocks]  # read before being made there
    kill: list[set[str]] = [set() for _ in fn.blocks]
    for i in cfg.order:
        for p in fn.blocks[i].params:
            kill[i].add(p.name)
        for inst in fn.blocks[i].insts:
            if plan.skipped(inst):
                continue
            for v in plan.reads(inst):
                if v.name not in kill[i]:
                    gen[i].add(v.name)
            for r in inst.results:
                kill[i].add(r.name)
    live: list[set[str]] = [set(g) for g in gen]
    changed = True
    while changed:
        changed = False
        for i in reversed(cfg.order):
            size = len(live[i])
            for s in cfg.succs[i]:
                live[i] |= live[s] - kill[i]
            changed = changed or len(live[i]) != size
    return live


def hints(plan: Plan) -> dict[str, list[str]]:
    """Values a branch copies into one another: the same local saves the copy."""
    out: dict[str, list[str]] = {}
    for i in plan.cfg.order:
        for t in plan.fn.blocks[i].insts[-1].targets:
            params = plan.fn.blocks[plan.cfg.index[t.block]].params
            for k in range(len(params)):
                a = t.args[k]
                if isinstance(a, Value):
                    out.setdefault(a.name, []).append(params[k].name)
                    out.setdefault(params[k].name, []).append(a.name)
    return out


def allocate(plan: Plan) -> None:
    fn, cfg = plan.fn, plan.cfg
    types: list[int] = [value_type(p.type) for p in fn.params]
    for i in range(len(fn.params)):
        plan.local[fn.params[i].name] = i
    live = liveness(plan)
    near = hints(plan)

    def pick(v: Value, busy: set[int]) -> None:
        kind = value_type(v.type)
        for name in near.get(v.name, []):
            if name in plan.local and types[plan.local[name]] == kind:
                if plan.local[name] not in busy:
                    plan.local[v.name] = plan.local[name]
                    busy.add(plan.local[name])
                    return
        for i in range(len(types)):
            if types[i] == kind and i not in busy:
                plan.local[v.name] = i
                busy.add(i)
                return
        types.append(kind)
        plan.local[v.name] = len(types) - 1
        busy.add(len(types) - 1)

    for i in cfg.order:
        b = fn.blocks[i]
        # what dies after each instruction
        after: set[str] = set()
        for s in cfg.succs[i]:
            after |= live[s]
        dying: list[list[Value]] = []
        for inst in reversed(b.insts):
            gone: list[Value] = []
            if not plan.skipped(inst):
                for r in inst.results:
                    if r.name not in after:
                        gone.append(r)
                    after.discard(r.name)
                for v in plan.reads(inst):
                    if v.name not in after:
                        gone.append(v)
                        after.add(v.name)
            dying.append(gone)
        dying.reverse()
        busy = {plan.local[name] for name in sorted(live[i])}
        for p in b.params:
            pick(p, busy)
        for p in b.params:
            if p.name not in after:
                busy.discard(plan.local[p.name])
        for k in range(len(b.insts)):
            inst = b.insts[k]
            if plan.skipped(inst):
                continue
            made = [r.name for r in inst.results]
            late = inst.op in REPEATS  # the operands are read after a result is written
            for v in dying[k]:
                if v.name not in made and not late:
                    busy.discard(plan.local[v.name])
            for r in inst.results:
                pick(r, busy)
            for v in dying[k]:
                if v.name in made or late:
                    busy.discard(plan.local[v.name])
    # the parameters keep their places; the others are grouped by type
    order = sorted([i for i in range(len(fn.params), len(types))], key=lambda n: (types[n], n))
    place = [i for i in range(len(types))]
    for i in range(len(order)):
        place[order[i]] = len(fn.params) + i
    for name in plan.local:
        plan.local[name] = place[plan.local[name]]
    plan.types = [types[n] for n in order]


