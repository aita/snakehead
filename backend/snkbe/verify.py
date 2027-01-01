# SPDX-License-Identifier: MIT
"""The verifier: what every pass and backend may take for granted.

Requires nothing. Guarantees, of a module it finds nothing wrong with:
- every name is declared once, and every type, layout, symbol, block and signature fits;
- a block ends with its one terminator, and the entry has no parameters and no predecessor;
- a value is written once, on every path to its uses, and *above* them in the function too, so
  one walk down the blocks meets each value before its uses;
- every block is reached, and a function that says `pure` does nothing beside its results;
- `slot` is only in the entry block, so a call's frame has one size.
"""

from __future__ import annotations

from snkbe.bits import is_signed
from snkbe.cfg import Cfg
from snkbe.ir import (
    ATTRIBUTES,
    CONVENTIONS,
    Block,
    FloatConst,
    Function,
    Global,
    Group,
    Init,
    Inst,
    IntConst,
    Module,
    Operand,
    Sig,
    Sym,
    Target,
    Text,
    Value,
    Zero,
    type_of,
)
from snkbe.layout import Array, Layout, Layouts, Leaf, MirError, Named, show_layout
from snkbe.printer import Printer, arg_kind
from snkbe.table import Arg, Effect, Op, Part, Table, bind, bindings, declared, effect_word, effects_of, in_class
from snkbe.ty import CODE, FNPTR, I8, Type, is_int, is_ptr, is_type, ptr, show_type


class Verifier:
    def __init__(self, module: Module, table: Table) -> None:
        self.module = module
        self.table = table
        self.errors: list[str] = []
        self.where = ""
        self.layouts = Layouts(module.data, [])  # the module's, once its structs are seen
        self.symbols: dict[str, Type] = {}
        self.sigs: dict[str, Sig] = {}
        self.printer = Printer(module, table)

    def wrong(self, what: str) -> None:
        self.errors.append(f"{self.where}: {what}")

    def run(self) -> list[str]:
        m = self.module
        if not self.declarations():
            return self.errors
        for g in m.globals:
            self.where = f"{g.name}"
            try:
                self.global_(g)
            except MirError as e:
                self.wrong(str(e))
        for f in m.functions:
            self.where = f"{f.name}"
            self.function(f)
        return self.errors

    def body(self, fn: Function) -> list[str]:
        """What is wrong with an op's body alone, in the module at hand."""
        if self.declarations():
            self.where = fn.name
            self.function(fn)
        return self.errors

    def declarations(self) -> bool:
        m = self.module
        self.where = "the module"
        names: list[str] = []
        for s in m.structs:
            if s.name in names:
                self.wrong(f"struct {s.name} is declared twice")
            names.append(s.name)
        try:
            self.layouts = m.layouts()
        except MirError as e:
            self.wrong(str(e))
            return False
        for g in m.globals:
            self.declare(g.name, ptr(g.space))
        for f in m.functions:
            self.declare(f.name, FNPTR)
            self.sigs[f.name] = f.sig()
        return True

    def declare(self, name: str, t: Type) -> None:
        if name in self.symbols:
            self.wrong(f"{name} is declared twice")
        self.symbols[name] = t

    # ---- globals

    def global_(self, g: Global) -> None:
        self.module.data.bits(ptr(g.space))
        if g.space == CODE:
            self.wrong("a global in the functions' address space")
        if (g.init is None) != (g.linkage == "import"):
            self.wrong("a global has an initial value unless it is imported")
        self.layouts.place(g.layout)
        if g.init is not None:
            self.init(g.init, g.layout)

    def init(self, init: Init, lay: Layout) -> None:
        match init:
            case Zero():
                pass
            case Text(data):
                unit = isinstance(lay, Array) and isinstance(lay.element, Leaf)
                if not unit or show_layout(lay) != f"[i8; {len(data)}]":
                    self.wrong(f"a string of {len(data)} bytes for {show_layout(lay)}")
            case Group(items):
                inner: list[Layout] = []
                if isinstance(lay, Array):
                    count = lay.count if lay.count is not None else 0
                    inner = [lay.element for _ in range(count)]
                elif isinstance(lay, Named):
                    inner = [f.layout for f in self.layouts.structs[lay.name].fields]
                if len(inner) != len(items):
                    self.wrong(f"{len(items)} initial values for {show_layout(lay)}")
                    return
                for i in range(len(items)):
                    self.init(items[i], inner[i])
            case IntConst(t, _) | FloatConst(t, _) | Sym(_, t):
                if not isinstance(lay, Leaf) or lay.type != t:
                    self.wrong(f"{show_type(t)} for {show_layout(lay)}")
                self.operand(init)

    # ---- functions

    def function(self, fn: Function) -> None:
        if fn.conv not in CONVENTIONS:
            self.wrong(f"no calling convention '{fn.conv}'")
        for a in fn.attrs:
            if a not in ATTRIBUTES and not effect_word(a):
                self.wrong(f"no attribute '{a}'")
        for t in [p.type for p in fn.params] + fn.results:
            self.known(t)
        if fn.linkage == "import" or not fn.blocks:
            if fn.linkage != "import" or fn.blocks:
                self.wrong("a function has a body unless it is imported")
            return
        # the shape first: the graph is made of it
        before = len(self.errors)
        blocks: dict[str, Block] = {}
        for b in fn.blocks:
            if b.name in blocks:
                self.wrong(f"'{b.name} is written twice")
            blocks[b.name] = b
            for i in range(len(b.insts)):
                name = b.insts[i].op
                if name not in self.table.defs:
                    self.wrong(f"'{b.name}: no instruction '{name}'")
                elif (self.table.defs[name].effect == Effect.END) != (i == len(b.insts) - 1):
                    self.wrong(f"'{b.name}: a block has one terminator, its last instruction")
            if not b.insts:
                self.wrong(f"'{b.name} is empty")
        for b in fn.blocks:
            for to in b.insts[-1].targets if b.insts else []:
                if to.block not in blocks:
                    self.wrong(f"'{b.name}: no block '{to.block}")
                elif to.block == fn.blocks[0].name:
                    self.wrong(f"'{b.name}: a branch to the entry")
        if fn.blocks[0].params:
            self.wrong("the entry's parameters are the function's")
        if len(self.errors) > before:
            return
        cfg = Cfg(fn)
        for i in range(len(fn.blocks)):
            if cfg.rank[i] < 0:
                self.wrong(f"nothing reaches '{fn.blocks[i].name}")
                return
        said = declared(fn)
        home: dict[str, int] = {}  # a value's block
        types: dict[str, Type] = {}
        for p in fn.params:
            self.define(p, 0, home, types)
        for i in range(len(fn.blocks)):
            b = fn.blocks[i]
            self.where = f"{fn.name} '{b.name}"
            for p in b.params:
                self.define(p, i, home, types)
            for inst in b.insts:
                self.where = f"{fn.name} '{b.name}: {inst.op}"
                uses = list(inst.args)
                for to in inst.targets:
                    uses.extend(to.args)
                for o in uses:
                    self.operand(o)
                    if isinstance(o, Value):
                        self.use(o, i, cfg, home, types)
                if len(self.errors) == before:
                    try:
                        self.inst(fn, i, inst, blocks)
                        if said is not None:
                            done = effects_of(self.table, self.module, inst)
                            if not said.covers(done):
                                self.wrong(f"the function says '{said.show()}', and this may do '{done.show()}'")
                    except MirError as e:
                        self.wrong(str(e))
                if len(self.errors) > before:
                    self.errors[-1] += f"\n    {self.shown(fn, inst)}"
                    return
                for r in inst.results:
                    self.define(r, i, home, types)

    def shown(self, fn: Function, inst: Inst) -> str:
        try:
            return self.printer.inst(fn, inst)
        except (MirError, AssertionError, IndexError):
            return f"{inst.op} (malformed)"

    def known(self, t: Type) -> None:
        if is_ptr(t):
            try:
                self.module.data.bits(t)
            except MirError as e:
                self.wrong(str(e))

    def define(self, v: Value, block: int, home: dict[str, int], types: dict[str, Type]) -> None:
        if v.name in home:
            self.wrong(f"{v.name} is defined twice")
        self.known(v.type)
        home[v.name] = block
        types[v.name] = v.type

    def use(
        self, v: Value, block: int, cfg: Cfg, home: dict[str, int], types: dict[str, Type]
    ) -> None:
        if v.name not in home:
            self.wrong(f"{v.name} is used above its definition, or has none")
        elif types[v.name] != v.type:
            self.wrong(f"{v.name} is {show_type(types[v.name])}, used as {show_type(v.type)}")
        elif not cfg.dominates(home[v.name], block):
            self.wrong(f"{v.name} is not defined on every path here")

    def operand(self, o: Operand) -> None:
        match o:
            case IntConst(t, n):
                if is_int(t):
                    if t.lang:
                        self.wrong(f"a number is no {show_type(t)}: `reinterpret` makes one")
                    if not is_signed(n, t.bits):
                        self.wrong(f"{n} is no signed {show_type(t)}")
                elif not is_ptr(t) or n != 0:
                    self.wrong(f"{n} is no {show_type(t)}")
            case Sym(name, t):
                if name not in self.symbols:
                    self.wrong(f"{name} is not declared")
                elif self.symbols[name] != t:
                    self.wrong(f"{name} is {show_type(self.symbols[name])}")
            case _:
                pass

    # ---- instructions

    def inst(self, fn: Function, block: int, inst: Inst, blocks: dict[str, Block]) -> None:
        d = self.table.get(inst.op)
        t = inst.type
        for word in inst.settings:
            if word not in d.settings:
                self.wrong(f"it has no setting '{word}'")
        if d.op is not None:
            self.op(d.op, inst)
            return
        if d.of is None:
            if t is not None:
                self.wrong("it has no type of its own")
        elif t is None or not in_class(t, d.of):
            self.wrong(f"its type has to be {d.of.value}")
            return
        if d.preds and inst.pred not in d.preds:
            self.wrong(f"no predicate '{inst.pred}'")
            return
        fixed = len(d.args)
        types = [type_of(a) for a in inst.args]
        variadic = Part.ARGS in d.syntax or Part.LIST in d.syntax
        chain = inst.path.count("")
        if len(types) != fixed + chain and not (variadic and len(types) >= fixed):
            self.wrong(f"{len(types)} operands, not {fixed + chain}")
            return
        for i in range(fixed + chain):
            self.arg(types[i], arg_kind(d, i), t, d.source is not None and in_class(types[i], d.source))
        results: list[Type] = []
        for r in d.results:
            results.append(I8 if r == Arg.COND or t is None else t)
        if Part.CALLEE in d.syntax:
            if inst.callee not in self.sigs:
                self.wrong(f"{inst.callee} is no function")
                return
            self.match(types, self.sigs[inst.callee].params, "operand")
            results = self.sigs[inst.callee].results
        if Part.SIG in d.syntax:
            if inst.sig is None:
                self.wrong("no signature")
                return
            self.match(types[1:], inst.sig.params, "operand")
            results = inst.sig.results
        if Part.LIST in d.syntax:
            self.match(types, fn.results, "result")
        self.match([r.type for r in inst.results], results, "result")
        if inst.op == "slot" and block != 0:
            self.wrong("a slot out of the entry block")
        targets = d.syntax.count(Part.TARGET)
        if Part.CASES in d.syntax:
            targets = len(inst.cases) + 1
            if len(inst.cases) != len(set(inst.cases)):
                self.wrong("a case is written twice")
        if len(inst.targets) != targets:
            self.wrong(f"{len(inst.targets)} targets, not {targets}")
        for target in inst.targets:
            self.target(target, blocks)
        rule = d.rule
        if rule is not None:
            said = rule(self.layouts, inst, types)
            if said:
                self.wrong(said)

    def op(self, op: Op, inst: Inst) -> None:
        if len(inst.generics) != len(op.bounds):
            self.wrong(f"{len(inst.generics)} generics, not {len(op.bounds)}")
            return
        for i in range(len(op.bounds)):
            b, g = op.bounds[i], inst.generics[i]
            if b.of is not None and not (isinstance(g, Type) and in_class(g, b.of)):
                self.wrong(f"{b.name} has to be {b.of.value}")
            if b.number is not None and not (isinstance(g, int) and is_signed(g, b.number.bits)):
                self.wrong(f"{b.name} has to be a number of {show_type(b.number)}")
        env = bindings(op, inst)
        self.match([type_of(a) for a in inst.args], [bind(p.type, env) for p in op.params], "operand")
        self.match([r.type for r in inst.results], [bind(r, env) for r in op.results], "result")

    def target(self, target: Target, blocks: dict[str, Block]) -> None:
        params = [p.type for p in blocks[target.block].params]
        self.match([type_of(a) for a in target.args], params, f"argument of '{target.block}")

    def match(self, have: list[Type], want: list[Type], what: str) -> None:
        if len(have) != len(want):
            self.wrong(f"{len(have)} {what}s, not {len(want)}")
            return
        for i in range(len(have)):
            if have[i] != want[i]:
                self.wrong(f"{what} {i + 1} is {show_type(have[i])}, not {show_type(want[i])}")

    def arg(self, have: Type, kind: Arg, t: Type | None, source: bool) -> None:
        match kind:
            case Arg.T:
                fits = is_type(t, have)
            case Arg.SOURCE:
                fits = source
            case Arg.COND:
                fits = have == I8
            case Arg.PTR:
                fits = is_ptr(have) and have.name != CODE and not have.lang
            case Arg.FNPTR:
                fits = have == FNPTR
            case Arg.INT:
                fits = is_int(have) and not have.lang
        if not fits:
            wanted = show_type(t) if kind == Arg.T and t is not None else kind.value
            self.wrong(f"an operand is {show_type(have)}, not {wanted}")


def verify(module: Module, table: Table) -> None:
    errors = Verifier(module, table).run()
    if errors:
        raise MirError("\n".join(errors))
