# SPDX-License-Identifier: MIT
"""EXPERIMENT (docs/design/coroutines.md): a pass of MIR by which a function may stop beneath any number of calls,
without a stack of its own: for WebAssembly, C and the interpreter alike.

A call of `$co_suspend(v)` stops: it says so in `$co_stopping` and returns. Behind each call that may have stopped the
word is tested (in Snakehead's own code the test of a pending exception, which is there anyway, does it); on the cold
side the function puts the values that are live there into a block of memory and returns too. It then has a second form,
`$f_go(block, value)`, which begins behind any of its calls. `$co_resume` calls that of the innermost function, gives its
result to the next one out, and so on, so a stop costs what was entered since the last one, not the depth.
"""

from __future__ import annotations

from dataclasses import dataclass, field

from snkbe.cfg import Cfg
from snkbe.ir import Block, FloatConst, Function, Inst, IntConst, Module, Operand, Sym, Target, Value, fn_sym
from snkbe.parser import parse
from snkbe.table import Table
from snkbe.ty import FNPTR, I8, I32, I64, PTR, Kind, Type, is_float, is_int

HEAD = 16  # a block's: outer, go, at, size class

RUNTIME = """
mir 0
layout unit=8 endian=little ptr<code>=%d ptr=%d

global $co_stopping : i8 = 0
global $co_passed : i64 = 0
global $co_newest : ptr = null
global $co_last : ptr = null
global $co_top : ptr = null
global $co_free : [1024 x ptr] = zero
global $co_more : [8 x i64] = zero
import fn $alloc(i32) -> ptr c

fn $co_suspend(i64 %%v) -> i64 {
@entry:
    store %%v, $co_passed
    store i8 1, $co_stopping
    ret 0
}

; %%k: a sixteenth of the size
fn $co_take(i32 %%k) -> ptr {
@entry:
    %%at = addr [1024 x ptr], $co_free[%%k]
    %%p = load ptr %%at
    %%none = icmp eq %%p, null
    brif %%none, @new, @old
@old:
    %%next = load ptr %%p
    store %%next, %%at
    ret %%p
@new:
    %%n = shl %%k, 4
    %%q = call $alloc(%%n)
    ret %%q
}
fn $co_give(ptr %%p, i32 %%k) {
@entry:
    %%at = addr [1024 x ptr], $co_free[%%k]
    %%next = load ptr %%at
    store %%next, %%p
    store %%p, %%at
    ret
}

; the block that a function puts itself into: its own from before, or a new one
fn $co_save(ptr %%was, i32 %%k, ptr<code> %%go, i32 %%at) -> ptr {
@entry:
    %%none = icmp eq %%was, null
    brif %%none, @new, @have(%%was)
@new:
    %%q = call $co_take(%%k)
    %%kp = ptradd %%q, %(size)d
    store %%k, %%kp
    %%gp = ptradd %%q, %(go)d
    store %%go, %%gp
    br @have(%%q)
@have(ptr %%s):
    %%ap = ptradd %%s, %(at)d
    store %%at, %%ap
    store ptr null, %%s
    %%last = load ptr $co_last
    %%first = icmp eq %%last, null
    brif %%first, @one, @more
@one:
    store %%s, $co_newest
    br @out
@more:
    store %%s, %%last
    br @out
@out:
    store %%s, $co_last
    ret %%s
}

; what stopped goes to $co_top, in front of `rest`
fn $co_stopped(ptr %%rest) -> i64 {
@entry:
    %%last = load ptr $co_last
    store %%rest, %%last
    %%n = load ptr $co_newest
    store %%n, $co_top
    store ptr null, $co_newest
    store ptr null, $co_last
    store i8 0, $co_stopping
    %%v = load i64 $co_passed
    ret %%v
}

; goes on with what is at $co_top; that is null when all of it has ended
export fn $co_resume(i64 %%v) -> i64 {
@entry:
    %%s0 = load ptr $co_top
    br @loop(%%s0, %%v)
@loop(ptr %%s, i64 %%x):
    %%rest = load ptr %%s
    %%gp = ptradd %%s, %(go)d
    %%go = load ptr<code> %%gp
    %%r = call_indirect (ptr, i64) -> i64 %%go(%%s, %%x)
    %%st = load i8 $co_stopping
    brif %%st, @stop, @done
@stop:
    %%w = call $co_stopped(%%rest)
    ret %%w
@done:
    %%kp = ptradd %%s, %(size)d
    %%k = load i32 %%kp
    call $co_give(%%s, %%k)
    store %%rest, $co_top
    %%end = icmp eq %%rest, null
    brif %%end, @out, @loop(%%rest, %%r)
@out:
    ret %%r
}
export fn $co_ended() -> i8 {
@entry:
    %%s = load ptr $co_top
    %%e = icmp eq %%s, null
    ret %%e
}
"""


def runtime(module: Module, table: Table) -> Module:
    code, data = module.data.bits(FNPTR), module.data.bits(PTR)
    text = RUNTIME.replace("%%", "\0").replace("%d", str(code), 1).replace("%d", str(data), 1)
    wide = data == 64
    for name, at in (("size", 20 if wide else 12), ("go", 8 if wide else 4), ("at", 16 if wide else 8)):
        text = text.replace(f"%({name})d", str(at))
    return parse(text.replace("\0", "%"), table)


def null() -> Operand:
    return IntConst(PTR, 0)


def zero(t: Type) -> Operand:
    return FloatConst(t, 0.0) if is_float(t) else IntConst(t, 0)


@dataclass
class Writer:
    """Instructions at the end of a block, with names of their own."""

    address: Type = I64  # an integer as wide as a pointer
    count: int = 0
    insts: list[Inst] = field(default_factory=list)

    def fresh(self, t: Type) -> Value:
        self.count += 1
        return Value(f"co{self.count}", t)

    def emit(self, op: str, t: Type | None, args: list[Operand], result: Type, callee: str = "") -> Value:
        out = self.fresh(result)
        self.insts.append(Inst(op, t, args, [out], callee=callee))
        return out

    def word(self, x: Operand, t: Type) -> Operand:
        """Any scalar as an i64."""
        if t.kind == Kind.FLOAT:
            t = Type(Kind.INT, t.bits)
            x = self.emit("bitsf", t, [x], t)
        if t.kind == Kind.PTR:
            t = self.address
            x = self.emit("ptoi", t, [x], t)
        return x if t == I64 else self.emit("zext", I64, [x], I64)

    def unword(self, x: Operand, t: Type) -> Operand:
        bits = self.address if t.kind == Kind.PTR else Type(Kind.INT, t.bits)
        y = x if bits == I64 else self.emit("trunc", bits, [x], bits)
        return y if is_int(t) else self.emit("itop" if t.kind == Kind.PTR else "fbits", t, [y], t)


def operands(inst: Inst) -> list[Operand]:
    out = list(inst.args)
    for t in inst.targets:
        out.extend(t.args)
    return out


def stopping_functions(module: Module) -> tuple[set[str], bool]:
    """The functions beneath which a stop may happen; whether an indirect call may."""
    def symbols(init: object) -> list[str]:
        if isinstance(init, Sym):
            return [init.name]
        return [s for x in getattr(init, "items", []) for s in symbols(x)]

    taken = {s for g in module.globals for s in symbols(g.init)}
    calls: dict[str, set[str]] = {}
    indirect: set[str] = set()
    for f in module.functions:
        calls[f.name] = set()
        for b in f.blocks:
            for i in b.insts:
                if i.op == "call":
                    calls[f.name].add(i.callee)
                elif i.op == "call_indirect":
                    indirect.add(f.name)
                taken.update(o.name for o in operands(i) if isinstance(o, Sym) and o.type == FNPTR)
    found = {"co_suspend"}
    through = False
    while True:
        more = {f for f, to in calls.items() if to & found or (through and f in indirect)} - found
        through_now = through or bool(taken & (found | more))
        if not more and through_now == through:
            return found, through
        found |= more
        through = through_now


class Split:
    """One function's two forms."""

    def __init__(self, fn: Function, found: set[str], through: bool, layouts: object) -> None:
        self.fn, self.found, self.through, self.layouts = fn, found, through, layouts
        self.w = Writer()
        self.stops: list[tuple[str, list[Value]]] = []  # of each: the block behind it, the call's results
        self.blocks: list[Block] = []

    def may_stop(self, i: Inst) -> bool:
        return (i.op == "call" and i.callee in self.found) or (i.op == "call_indirect" and self.through)

    def heap_slots(self) -> None:
        """Memory of the frame's own, which others may have the address of, goes into the heap."""
        held: list[tuple[Value, int]] = []
        for b in self.fn.blocks:
            out: list[Inst] = []
            for i in b.insts:
                if i.op == "slot":
                    assert i.layout is not None
                    k = (max(self.layouts.place(i.layout).size, 8) + 15) // 16  # type: ignore[attr-defined]
                    held.append((i.results[0], k))
                    out.append(Inst("call", None, [IntConst(I32, k)], i.results, callee="co_take", line=i.line))
                else:
                    out.append(i)
            b.insts = out
        for b in self.fn.blocks:
            if held and b.insts[-1].op == "ret":
                b.insts[-1:-1] = [Inst("call", None, [v, IntConst(I32, k)], [], callee="co_give") for v, k in held]

    def split(self) -> None:
        for b in self.fn.blocks:
            now = Block(b.name, b.params, [])
            self.blocks.append(now)
            for i in b.insts:
                now.insts.append(i)
                if self.may_stop(i):
                    k = len(self.stops)
                    behind = Block(f"co_{k}", [], [])
                    self.stops.append((behind.name, i.results))
                    self.w.insts = now.insts
                    st = self.w.emit("load", I8, [Sym("co_stopping", PTR)], I8)
                    now.insts.append(Inst("brif", None, [st], targets=[Target(f"co_stop{k}", []), Target(behind.name, [])]))
                    now = behind
                    self.blocks.append(now)

    def live(self) -> dict[str, list[Value]]:
        """What each block (of the split form) reads that is made outside it."""
        into: dict[str, dict[str, Value]] = {b.name: {} for b in self.blocks}
        changed = True
        while changed:
            changed = False
            for b in reversed(self.blocks):
                need: dict[str, Value] = {}
                for i in b.insts:
                    for t in i.targets:
                        need.update(into.get(t.block, {}))
                for i in reversed(b.insts):
                    for r in i.results:
                        need.pop(r.name, None)
                    for o in operands(i):
                        if isinstance(o, Value):
                            need[o.name] = o
                for p in b.params:
                    need.pop(p.name, None)
                if need.keys() != into[b.name].keys():
                    into[b.name] = need
                    changed = True
        return {n: [v[k] for k in sorted(v)] for n, v in into.items()}

    def save(self, k: int, was: Operand, live: list[Value], renamed: dict[str, Operand], go: bool) -> Block:
        self.w.insts = []
        s = self.w.emit("call", None, [was, IntConst(I32, self.size), fn_sym(self.fn.name + "_go"), IntConst(I32, k)], PTR, "co_save")
        for n, v in enumerate(live):
            at = self.w.emit("ptradd", PTR, [s, IntConst(I32, HEAD * self.scale + 8 * n)], PTR)
            self.w.insts.append(Inst("store", v.type, [renamed.get(v.name, v), at]))
        self.w.insts.append(Inst("ret", None, [IntConst(I64, 0)] if go else [zero(t) for t in self.fn.results]))
        return Block(f"co_stop{k}", [], self.w.insts)

    def both(self, scale: int) -> tuple[Function, Function]:
        self.scale = scale
        self.w.address = I64 if scale == 2 else I32
        self.heap_slots()
        self.split()
        live = self.live()
        kept = [[v for v in live[name] if v.name not in {r.name for r in results}] for name, results in self.stops]
        self.size = (HEAD * scale + 8 * max(len(k) for k in kept) + 15) // 16
        f = self.fn
        first = Function(f.name, f.params, f.results, list(self.blocks), f.linkage, f.conv, f.attrs)
        first.blocks += [self.save(k, null(), kept[k], {}, False) for k in range(len(self.stops))]
        return first, self.second(live, kept)

    def second(self, live: dict[str, list[Value]], kept: list[list[Value]]) -> Function:
        """The form that begins behind a call: every block gets all it reads as parameters, so that each may be the first."""
        f = self.fn
        s, got = Value("co_s", PTR), Value("co_got", I64)
        blocks: list[Block] = []
        self.w.insts = []
        ap = self.w.emit("ptradd", PTR, [s, IntConst(I32, 8 * self.scale)], PTR)
        at = self.w.emit("load", I32, [ap], I32)
        ways = [Target(f"co_way{k}", []) for k in range(len(self.stops))]
        self.w.insts.append(Inst("switch", I32, [at], targets=[*ways, Target("co_never", [])], cases=list(range(len(ways)))))
        blocks.append(Block("co_entry", [], self.w.insts))
        blocks.append(Block("co_never", [], [Inst("unreachable")]))
        for k, (name, results) in enumerate(self.stops):
            self.w.insts = []
            have: dict[str, Operand] = {}
            for n, v in enumerate(kept[k]):
                p = self.w.emit("ptradd", PTR, [s, IntConst(I32, HEAD * self.scale + 8 * n)], PTR)
                have[v.name] = self.w.emit("load", v.type, [p], v.type)
            for n, r in enumerate(results):
                if not any(v.name == r.name for v in live[name]):
                    continue
                if n == 0:
                    have[r.name] = self.w.unword(got, r.type)
                else:
                    p = self.w.emit("ptradd", PTR, [Sym("co_more", PTR), IntConst(I32, 8 * n)], PTR)
                    have[r.name] = self.w.unword(self.w.emit("load", I64, [p], I64), r.type)
            self.w.insts.append(Inst("br", targets=[Target(name, [have[v.name] for v in live[name]])]))
            blocks.append(Block(f"co_way{k}", [], self.w.insts))
        for b_at, b in enumerate(self.blocks):
            names: dict[str, Operand] = {v.name: Value(f"{v.name}_at{b_at}", v.type) for v in live[b.name]}

            def of(o: Operand) -> Operand:
                return names.get(o.name, o) if isinstance(o, Value) else o

            out: list[Inst] = []
            for i in b.insts:
                new = Inst(i.op, i.type, [of(o) for o in i.args], i.results, i.pred, i.align, i.callee, i.sig, i.layout, i.path, [], i.cases, i.line)
                new.targets = [
                    t if t.block.startswith("co_stop") else Target(t.block, [of(o) for o in t.args] + [of(v) for v in live[t.block]])
                    for t in i.targets
                ]
                if i.op == "ret":
                    self.w.insts = out
                    words = [self.w.word(o, t) for o, t in zip(new.args, f.results)]
                    for n in range(1, len(words)):
                        p = self.w.emit("ptradd", PTR, [Sym("co_more", PTR), IntConst(I32, 8 * n)], PTR)
                        out.append(Inst("store", I64, [words[n], p]))
                    new.args = [words[0] if words else IntConst(I64, 0)]
                out.append(new)
            params = b.params + [v for v in names.values() if isinstance(v, Value)]
            blocks.append(Block(b.name, params, out))
            for i in out:
                for t in i.targets:
                    if t.block.startswith("co_stop"):
                        k = int(t.block.removeprefix("co_stop"))
                        blocks.append(self.save(k, s, kept[k], names, True))
        go = Function(f.name + "_go", [s, got], [I64], blocks, "", "fast", ["cold"])
        reached = set(Cfg(go).order)
        go.blocks = [b for n, b in enumerate(blocks) if n in reached]
        return go


def add_stops(module: Module, table: Table, leave: list[str] | None = None) -> Module:
    """The module with the runtime above, and each function that may stop in both forms (not those of `leave`, which resume)."""
    lib = runtime(module, table)
    found, through = stopping_functions(module)
    found -= set(leave or [])
    layouts = module.layouts()
    scale = module.data.bits(PTR) // 32
    out: list[Function] = []
    for f in module.functions:
        if not f.blocks and lib.function(f.name) is not None:
            continue
        if not f.blocks or f.name not in found:
            out.append(f)
            continue
        out.extend(Split(f, found, through, layouts).both(scale))
    have = {f.name for f in out}
    module.globals = [g for g in module.globals if g.init is not None or not g.name.startswith("co_")] + lib.globals
    module.functions = out + [f for f in lib.functions if f.name not in have]
    return module


def driven(module: Module, table: Table, name: str) -> None:
    """For tests: $name begins its old self and resumes it until it ends."""
    f = module.function(name)
    assert f is not None
    f.name, linkage, f.linkage = name + "_inner", f.linkage, ""
    go = module.function(name + "_go")
    if go is None:   # it cannot stop
        f.name, f.linkage = name, linkage
        return
    w = Writer(I64 if module.data.bits(PTR) == 64 else I32)
    results = [Value(f"r{n}", t) for n, t in enumerate(f.results)]
    st = Value("st", I8)
    params = [Value(f"a{n}", p.type) for n, p in enumerate(f.params)]
    blocks = [Block("entry", [], [
        Inst("call", None, list(params), results, callee=f.name),
        Inst("load", I8, [Sym("co_stopping", PTR)], [st]),
        Inst("brif", None, [st], targets=[Target("stop", []), Target("out", list(results))])])]
    v, x, r, e = Value("v", I64), Value("x", I64), Value("r", I64), Value("e", I8)
    blocks.append(Block("stop", [], [Inst("call", None, [null()], [v], callee="co_stopped"), Inst("br", targets=[Target("again", [v])])]))
    blocks.append(Block("again", [x], [   # (sends back what it was given)
        Inst("call", None, [x], [r], callee="co_resume"),
        Inst("call", None, [], [e], callee="co_ended"),
        Inst("brif", None, [e], targets=[Target("end", []), Target("again", [r])])]))
    args: list[Operand] = []
    for n, t in enumerate(f.results):
        if n == 0:
            args.append(w.unword(r, t))
        else:
            p = w.emit("ptradd", PTR, [Sym("co_more", PTR), IntConst(I32, 8 * n)], PTR)
            args.append(w.unword(w.emit("load", I64, [p], I64), t))
    blocks.append(Block("end", [], [*w.insts, Inst("br", targets=[Target("out", args)])]))
    outs = [Value(f"o{n}", t) for n, t in enumerate(f.results)]
    blocks.append(Block("out", outs, [Inst("ret", None, list(outs))]))
    module.functions.append(Function(name, params, f.results, blocks, linkage, f.conv))
