# SPDX-License-Identifier: MIT
"""Finds what integers a value can be, and takes out the tests this decides.

Requires `core-types`: ops are expanded, and it knows none. Keeps every property. It takes a block to be
unreached until an edge into it is found that may be taken (Wegman and Zadeck), so a test that a loop
would need only if it had failed before is decided too. A branch tells more of what it compared, in
the blocks it alone leads to. What an instruction gives is in RULES.
"""

from __future__ import annotations

from collections.abc import Callable
from dataclasses import dataclass, replace

from snkbe import bits
from snkbe.cfg import Cfg, drop_unreached
from snkbe.ir import Function, Inst, IntConst, Module, Operand, Target, Value, type_of
from snkbe.passes import Pass
from snkbe.table import Table
from snkbe.ty import Type, is_int


@dataclass(frozen=True)
class Range:
    """What is known of an integer: its least and greatest value (signed), and how many low bits are 0."""

    lo: int
    hi: int
    zeros: int = 0


WIDEN = 3  # a value that grew so often grows to the next number the function speaks of
END = 9  # ... and so often, to its type's last one


def full(t: Type) -> Range:
    return Range(bits.least(t.bits), bits.low_mask(t.bits)) if t.bits else Range(0, 0)


def exactly(n: int, t: Type) -> Range:
    return Range(n, n, bits.ctz(n, t.bits) if n else t.bits)


def join(a: Range, b: Range) -> Range:
    return Range(min(a.lo, b.lo), max(a.hi, b.hi), min(a.zeros, b.zeros))


def within(lo: int, hi: int, zeros: int, t: Type) -> Range:
    """The range, if it is one of the type's; else the result may have wrapped."""
    whole = full(t)
    if lo < whole.lo or hi > whole.hi:
        return Range(whole.lo, whole.hi, min(zeros, t.bits))
    return Range(lo, hi, min(zeros, t.bits))


def fits(lo: int, hi: int, t: Type) -> bool:
    return full(t).lo <= lo and hi <= full(t).hi


# ---- the core's instructions: operands' ranges, the result's type

Rule = Callable[[list[Range], Type], Range]


def products(a: Range, b: Range) -> list[int]:
    return [a.lo * b.lo, a.lo * b.hi, a.hi * b.lo, a.hi * b.hi]


def of_add(a: list[Range], t: Type) -> Range:
    return within(a[0].lo + a[1].lo, a[0].hi + a[1].hi, min(a[0].zeros, a[1].zeros), t)


def of_sub(a: list[Range], t: Type) -> Range:
    return within(a[0].lo - a[1].hi, a[0].hi - a[1].lo, min(a[0].zeros, a[1].zeros), t)


def of_mul(a: list[Range], t: Type) -> Range:
    p = products(a[0], a[1])
    return within(min(p), max(p), a[0].zeros + a[1].zeros, t)


def of_and(a: list[Range], t: Type) -> Range:
    zeros = max(a[0].zeros, a[1].zeros)
    tops = [x.hi for x in a if x.lo >= 0]
    if not tops:
        return Range(full(t).lo, full(t).hi, zeros)
    hi = min(tops)
    # (a mask below the lowest bit that may be set)
    return Range(0, 0, t.bits) if hi < 1 << zeros else Range(0, hi, zeros)


def of_or(a: list[Range], t: Type) -> Range:
    zeros = min(a[0].zeros, a[1].zeros)
    if a[0].lo < 0 or a[1].lo < 0:
        return Range(full(t).lo, full(t).hi, zeros)
    return Range(0, (1 << max(a[0].hi, a[1].hi).bit_length()) - 1, zeros)


def count(a: Range, t: Type) -> int:
    """A shift's count, if it is one number; else -1."""
    return a.lo & (t.bits - 1) if a.lo == a.hi else -1


def of_shl(a: list[Range], t: Type) -> Range:
    n = count(a[1], t)
    return full(t) if n < 0 else within(a[0].lo << n, a[0].hi << n, a[0].zeros + n, t)


def of_ashr(a: list[Range], t: Type) -> Range:
    n = count(a[1], t)
    if n < 0:
        return Range(min(a[0].lo, 0), max(a[0].hi, 0))
    return Range(a[0].lo >> n, a[0].hi >> n, max(a[0].zeros - n, 0))


def of_lshr(a: list[Range], t: Type) -> Range:
    n = count(a[1], t)
    if a[0].lo >= 0 and n >= 0:
        return of_ashr(a, t)
    return Range(0, (1 << (t.bits - n)) - 1) if n > 0 else full(t)


def of_srem(a: list[Range], t: Type) -> Range:
    most = max(abs(a[1].lo), abs(a[1].hi)) - 1
    if most < 0:
        return full(t)
    # (a multiple of 2^k divided by one leaves one)
    zeros = min(a[0].zeros, a[1].zeros)
    return Range(max(min(a[0].lo, 0), -most), min(max(a[0].hi, 0), most), zeros)


def of_same(a: list[Range], t: Type) -> Range:
    return a[0]


def of_zext(a: list[Range], t: Type) -> Range:
    return a[0] if a[0].lo >= 0 else Range(0, bits.low_mask(t.bits))


def of_trunc(a: list[Range], t: Type) -> Range:
    return within(a[0].lo, a[0].hi, a[0].zeros, t)


def of_select(a: list[Range], t: Type) -> Range:
    if a[0].lo > 0 or a[0].hi < 0:
        return a[1]
    return a[2] if a[0].lo == 0 and a[0].hi == 0 else join(a[1], a[2])


RULES: dict[str, Rule] = {
    "add": of_add, "sub": of_sub, "mul": of_mul, "and": of_and, "or": of_or, "xor": of_or, "shl": of_shl,
    "ashr": of_ashr, "lshr": of_lshr, "srem": of_srem, "sext": of_same, "zext": of_zext, "trunc": of_trunc,
    "select": of_select,
}  # fmt: skip


def overflow(inst: Inst, a: list[Range], t: Type) -> Range:
    """The second result of `add_ovf` and its like: 0 where no result can be too large."""
    if inst.op == "add_ovf":
        no = fits(a[0].lo + a[1].lo, a[0].hi + a[1].hi, t)
    elif inst.op == "sub_ovf":
        no = fits(a[0].lo - a[1].hi, a[0].hi - a[1].lo, t)
    elif inst.op == "mul_ovf":
        no = fits(min(products(a[0], a[1])), max(products(a[0], a[1])), t)
    else:
        no = False
    return Range(0, 0, 8) if no else Range(0, 1)


NOT: dict[str, str] = {"eq": "ne", "ne": "eq", "slt": "sge", "sge": "slt", "sgt": "sle", "sle": "sgt"}
TURNED: dict[str, str] = {"eq": "eq", "ne": "ne", "slt": "sgt", "sgt": "slt", "sle": "sge", "sge": "sle"}


def compare(pred: str, a: Range, b: Range) -> Range:
    """What `a pred b` can be."""
    if a.lo >= 0 and b.lo >= 0 and pred[0] == "u":
        pred = "s" + pred[1:]
    yes = no = False
    if pred in ["slt", "sge"]:
        yes, no = a.hi < b.lo, a.lo >= b.hi
    elif pred in ["sgt", "sle"]:
        yes, no = a.lo > b.hi, a.hi <= b.lo
    elif pred in ["eq", "ne"]:
        yes, no = a.lo == a.hi == b.lo == b.hi, a.hi < b.lo or b.hi < a.lo
    if pred in ["sge", "sle", "ne"]:
        yes, no = no, yes
    return Range(1, 1) if yes else Range(0, 0, 8) if no else Range(0, 1)


def narrow(pred: str, a: Range, b: Range) -> Range | None:
    """a, where `a pred b` holds; None: it cannot hold."""
    lo, hi = a.lo, a.hi
    step = 1 << min(a.zeros, b.zeros)  # both are multiples of it
    if pred == "slt":
        hi = min(hi, b.hi - step)
    elif pred == "sle":
        hi = min(hi, b.hi)
    elif pred == "sgt":
        lo = max(lo, b.lo + step)
    elif pred == "sge":
        lo = max(lo, b.lo)
    elif pred == "eq":
        lo, hi = max(lo, b.lo), min(hi, b.hi)
        return Range(lo, hi, max(a.zeros, b.zeros)) if lo <= hi else None
    elif pred == "ne" and b.lo == b.hi:
        lo += step if lo == b.lo else 0
        hi -= step if hi == b.lo else 0
    return Range(lo, hi, a.zeros) if lo <= hi else None


# ---- the analysis


class Ranges:
    def __init__(self, fn: Function, assumed: dict[str, Range]) -> None:
        self.fn = fn
        self.cfg = Cfg(fn)
        self.facts: dict[str, Range] = {}  # a value that has none is not reached yet
        self.grown: dict[str, int] = {}
        self.made: dict[str, Inst] = {}
        self.home: dict[str, int] = {}  # a block's parameter: its block
        self.taken: dict[tuple[int, int], bool] = {}  # an edge, by its block and which of its targets it is
        self.into: list[list[tuple[int, int]]] = [[] for _ in fn.blocks]
        self.known: list[dict[str, Range]] = [{} for _ in fn.blocks]  # more, by what led to the block
        self.changed = True
        self.marks: list[int] = []  # numbers a loop may stop at
        for name in assumed:
            self.marks += [assumed[name].lo, assumed[name].hi]
        for b in fn.blocks:
            for inst in b.insts:
                self.marks += [a.value for a in inst.args if isinstance(a, IntConst)]
        for p in fn.params:
            if is_int(p.type):
                self.facts[p.name] = assumed.get(p.name, full(p.type))
        for i in range(len(fn.blocks)):
            b = fn.blocks[i]
            for p in b.params:
                self.home[p.name] = i
            for inst in b.insts:
                for r in inst.results:
                    self.made[r.name] = inst
            targets = self.cfg.targets[i]
            for k in range(len(targets)):
                self.into[targets[k]].append((i, k))

    def fact(self, o: Operand, block: int) -> Range:
        t = type_of(o)
        if isinstance(o, IntConst) and is_int(t):
            return exactly(o.value, t)
        if not isinstance(o, Value) or not is_int(t):
            return full(t)
        have = self.facts.get(o.name, full(t))
        if o.name in self.known[block]:
            more = self.known[block][o.name]
            lo, hi = max(have.lo, more.lo), min(have.hi, more.hi)
            if lo <= hi:
                return Range(lo, hi, max(have.zeros, more.zeros))
        return have

    def grow(self, v: Value, new: Range) -> None:
        if not is_int(v.type):
            return
        if v.name not in self.facts:
            self.facts[v.name] = new
            self.changed = True
            return
        old = self.facts[v.name]
        now = join(old, new)
        if now == old:
            return
        n = self.grown.get(v.name, 0) + 1
        self.grown[v.name] = n
        if n > WIDEN:
            whole = full(v.type)
            lo, hi = now.lo, now.hi
            if lo < old.lo:
                lo = whole.lo if n > END else max([m for m in self.marks if m <= lo], default=whole.lo)
            if hi > old.hi:
                hi = whole.hi if n > END else min([m for m in self.marks if m >= hi], default=whole.hi)
            now = Range(max(lo, whole.lo), min(hi, whole.hi), now.zeros)
        self.facts[v.name] = now
        self.changed = True

    def run(self) -> None:
        """Sweeps down the blocks until nothing changes. Facts only grow, and each a few times."""
        while self.changed:
            self.changed = False
            for i in self.cfg.order:
                edges = [e for e in self.into[i] if e in self.taken]
                if i != 0 and not edges:
                    continue
                self.known[i] = {} if i == 0 else dict(self.known[self.cfg.idom[i]])
                if len(edges) == 1:
                    self.learn(i, edges[0])
                self.block(i, edges)

    def block(self, i: int, edges: list[tuple[int, int]]) -> None:
        b = self.fn.blocks[i]
        for k in range(len(b.params)):
            for source, which in edges:
                args = self.fn.blocks[source].insts[-1].targets[which].args
                self.grow(b.params[k], self.arg(args[k], source, which))
        for inst in b.insts[:-1]:
            got = self.results(inst, [self.fact(a, i) for a in inst.args])
            for k in range(len(inst.results)):
                self.grow(inst.results[k], got[k])
        last = b.insts[-1]
        for which in self.ways(last, i):
            if (i, which) not in self.taken:
                self.taken[(i, which)] = True
                self.changed = True

    def arg(self, o: Operand, source: int, which: int) -> Range:
        """What goes along an edge: the branch may say more of it."""
        have = self.fact(o, source)
        if isinstance(o, Value):
            for name, more in self.said(source, which):
                if name == o.name:
                    have = Range(max(have.lo, more.lo), min(have.hi, more.hi), max(have.zeros, more.zeros))
        return have

    def ways(self, last: Inst, i: int) -> list[int]:
        """The targets a branch may take."""
        if last.op == "brif":
            on = self.fact(last.args[0], i)
            return [1] if on.lo == 0 and on.hi == 0 else [0] if on.lo > 0 or on.hi < 0 else [0, 1]
        if last.op == "switch":
            on = self.fact(last.args[0], i)
            return [k for k in range(len(last.cases)) if on.lo <= last.cases[k] <= on.hi] + [len(last.cases)]
        return list(range(len(last.targets)))

    def results(self, inst: Inst, a: list[Range]) -> list[Range]:
        if inst.op == "icmp" and is_int(type_of(inst.args[0])):
            return [compare(inst.pred, a[0], a[1])]
        out: list[Range] = []
        for r in inst.results:
            if inst.op in RULES and is_int(r.type):
                out.append(RULES[inst.op](a, r.type))
            elif inst.op in ["icmp", "fcmp"]:
                out.append(Range(0, 1))
            else:
                out.append(full(r.type))
        if inst.op in ["add_ovf", "sub_ovf", "mul_ovf"]:
            t = inst.results[0].type
            out[0] = RULES[inst.op.removesuffix("_ovf")](a, t)
            out[1] = overflow(inst, a, t)
        return out

    # ---- what a branch tells

    def learn(self, i: int, edge: tuple[int, int]) -> None:
        for name, more in self.said(edge[0], edge[1]):
            self.known[i][name] = more

    def no_bits(self, x: Operand, source: int, out: list[tuple[str, Range]]) -> None:
        """x is 0. If it is `and(v, 7)`, v ends in three zeros; and so both a and b if v is `or(a, b)`."""
        if not isinstance(x, Value) or x.name not in self.made:
            return
        inst = self.made[x.name]
        mask = inst.args[1] if inst.op == "and" else None
        k = low_bits(mask.value) if isinstance(mask, IntConst) else 0
        todo = [inst.args[0]] if k else []
        while todo:
            v = todo.pop()
            if not isinstance(v, Value):
                continue
            have = self.fact(v, source)
            out.append((v.name, Range(have.lo, have.hi, max(have.zeros, k))))
            if v.name in self.made and self.made[v.name].op == "or":
                todo += self.made[v.name].args

    def said(self, source: int, which: int) -> list[tuple[str, Range]]:
        last = self.fn.blocks[source].insts[-1]
        if last.op != "brif" or last.targets[0].block == last.targets[1].block:
            return []
        on = last.args[0]
        holds = which == 0
        # back to the comparison: through `eq(c, 0)`, and a parameter that has one way in so far
        while isinstance(on, Value):
            if on.name in self.home:
                at = self.home[on.name]
                edges = [e for e in self.into[at] if e in self.taken]
                if len(edges) != 1:
                    return []
                names = [p.name for p in self.fn.blocks[at].params]
                on = self.fn.blocks[edges[0][0]].insts[-1].targets[edges[0][1]].args[names.index(on.name)]
                continue
            if on.name not in self.made:
                return []
            inst = self.made[on.name]
            if inst.op != "icmp":
                return []
            a = [self.fact(x, source) for x in inst.args]
            pred = inst.pred
            x, y = inst.args[0], inst.args[1]
            if pred in ["eq", "ne"] and isinstance(y, IntConst) and y.value == 0 and type_of(x).bits == 8:
                holds = holds == (pred == "ne")
                on = x
                continue
            if pred not in NOT or not is_int(type_of(x)):
                return []
            pred = pred if holds else NOT[pred]
            out: list[tuple[str, Range]] = []
            if pred == "eq" and isinstance(y, IntConst) and y.value == 0:
                self.no_bits(x, source, out)
            for o, p, mine, other in [(x, pred, a[0], a[1]), (y, TURNED[pred], a[1], a[0])]:
                got = narrow(p, mine, other)
                if isinstance(o, Value) and got is not None:
                    out.append((o.name, got))
            return out
        return []


def low_bits(n: int) -> int:
    """k, if n is k ones in the low bits; else 0."""
    return n.bit_length() if n > 0 and n & (n + 1) == 0 else 0


def apply(fn: Function, r: Ranges) -> None:
    """Puts numbers for what is one, and a cheaper instruction for a division; branches that are decided go one way."""
    for i in r.cfg.order:
        b = fn.blocks[i]
        for inst in b.insts:
            a = [r.fact(x, i) for x in inst.args]
            inst.args = numbers(inst.args, a)
            by = inst.args[1] if inst.op in ["srem", "sdiv"] else None
            if isinstance(by, IntConst) and by.value > 0 and by.value & (by.value - 1) == 0 and a[0].lo >= 0:
                # what is not negative is divided by a power of two with a shift
                rest = inst.op == "srem"
                inst.op = "and" if rest else "ashr"
                inst.args[1] = IntConst(by.type, by.value - 1 if rest else by.value.bit_length() - 1)
            for t in inst.targets:
                t.args = numbers(t.args, [r.fact(x, i) for x in t.args])
        last = b.insts[-1]
        ways = r.ways(last, i)
        if len(last.targets) > 1 and len(ways) == 1:
            to = last.targets[ways[0]]
            b.insts[-1] = Inst("br", targets=[Target(to.block, to.args)], line=last.line)
    drop_unreached(fn)


def numbers(args: list[Operand], facts: list[Range]) -> list[Operand]:
    out: list[Operand] = []
    for i in range(len(args)):
        t = type_of(args[i])
        one = is_int(t) and not t.lang and facts[i].lo == facts[i].hi
        out.append(IntConst(replace(t), facts[i].lo) if one else args[i])
    return out


def ranges(module: Module, table: Table, assumed: dict[str, dict[str, Range]]) -> None:
    """`assumed`: what is known of functions' parameters, by the function and the parameter."""
    for fn in module.functions:
        if fn.blocks:
            r = Ranges(fn, assumed.get(fn.name, {}))
            r.run()
            apply(fn, r)


RANGES = Pass("ranges", lambda module, table: ranges(module, table, {}), ["core-types"], [])
