# SPDX-License-Identifier: MIT
"""Where the lowering will declare each local of a body, which are plain machine integers, what a generator closes, the
order of a module's definitions, and which C++ names meet (compiler/ocaml/src/semantic/cpp_shape.ml, where the rules are
explained)."""

from __future__ import annotations

from dataclasses import dataclass

from hir.callgraph import func_key
from hir.hir import (
    Assign,
    AugLocal,
    Await,
    Builtin,
    Call,
    CBuiltin,
    CFunc,
    CGeneric,
    Closure,
    Cls,
    CMethod,
    Comp,
    Const,
    Enum,
    Expr,
    ForIter,
    ForList,
    ForRange,
    Func,
    Leaf,
    Local,
    Meth,
    Module,
    Param,
    Program,
    Raise,
    Return,
    Stmt,
    TAny,
    TClass,
    TCoro,
    TDict,
    TDictView,
    TFrozenSet,
    TFunc,
    TInt,
    TIter,
    TList,
    TOptional,
    Try,
    TSet,
    TTuple,
    TTupleOf,
    TUnion,
    Ty,
    Unpack,
    Var,
    While,
    With,
    Yield,
    YieldFrom,
    children,
    find_method,
    generic_of,
    stmt_exprs,
    sub_blocks,
)
from hir.type_names import ty_key
from semantic.names import cpp, escape, is_set_flag, join, set_flag
from semantic.range_walk import Analysis, FieldRange, Info
from semantic.ranges import WORD, Range, Ranges
from syntax.pyast import Loc

# the locals whose value a block's if chain sets in its branches
REFLECT_VALUES = ["$rmeth_value_", "$ftype_value_", "$tcall_value_"]
# x op= y of a machine integer
WORD_OPS = ("add", "sub", "mult", "bitand", "bitor", "bitxor", "floordiv", "mod", "lshift", "rshift", "pow")
LONG_LOOP = 1 << 46  # steps no loop is taken to make


# -- the variables a statement mentions -------------------------------------------------------


def add_vars(x: Expr, out: list[Var]) -> None:
    match x.e:
        case Local(v):
            out.append(v)
        case Closure(f):
            out.extend(f.captures)  # read when it is made
        case Comp(_, r) if any(r.name.startswith(p) for p in REFLECT_VALUES):
            out.append(r)
        case _:
            for y in children(x):
                add_vars(y, out)


def vars_in(x: Expr) -> list[Var]:
    """The variables read, the last first."""
    out: list[Var] = []
    add_vars(x, out)
    out.reverse()
    return out


def one(v: Var | None) -> list[Var]:
    return [] if v is None else [v]


def own_vars(s: Stmt) -> list[Var]:
    """Those a statement mentions itself, not in its nested blocks."""
    read = [v for x in stmt_exprs(s) for v in vars_in(x)]
    match s.s:
        case Assign(v, _) | AugLocal(v, _, _) | ForRange(v) | ForList(v) | ForIter(v):
            return [v] + read
        case Unpack(vs, _):
            return vs + read
        case Yield(_, t) | YieldFrom(_, t) | Await(_, t):
            return one(t) + read
        case Raise(_, t) | With(_, t):
            return read + one(t)
        case _:
            return read


def handler_vars(s: Stmt) -> list[Var]:
    match s.s:
        case Try(_, hs):
            return [h.var for h in hs if h.var is not None]
        case _:
            return []


def add_handler_vars(body: list[Stmt], out: list[Var]) -> None:
    for s in body:
        out.extend(handler_vars(s))
        for b in sub_blocks(s):
            add_handler_vars(b, out)


def add_body_vars(body: list[Stmt], seen: dict[int, bool], out: list[Var]) -> None:
    for s in body:
        for v in own_vars(s):
            if not v.is_global and v.id not in seen:
                seen[v.id] = True
                out.append(v)
        for h in handler_vars(s):
            seen[h.id] = True
            out.append(h)
        for b in sub_blocks(s):
            add_body_vars(b, seen, out)


def collect_vars(body: list[Stmt]) -> list[Var]:
    """The variables a body mentions, its handlers' included, but no module variable: the last found first."""
    out: list[Var] = []
    add_body_vars(body, {}, out)
    out.reverse()
    return out


def place_params(params: list[Param], body: list[Stmt]) -> list[Var]:
    """The locals the C++ does not declare where it first assigns them: the parameters, what the handlers bind."""
    bound: list[Var] = []
    add_handler_vars(body, bound)
    bound.reverse()
    return [q.var for q in params] + bound


# -- __exit__ ---------------------------------------------------------------------------------


def base_exit(m: Meth) -> Meth | None:
    return None if m.cls.base is None else find_method(m.cls.base, "__exit__")


def exit_takes_anys(m: Meth, dynamic: dict[str, bool]) -> bool:
    """Whether the C++ exit_ takes three Anys: dynamic code's, of parameters without annotations. The topmost class of
    the chain says. `dynamic`: the modules of dynamic code."""
    above = base_exit(m)
    if above is not None:
        return exit_takes_anys(above, dynamic)
    plain = all(q.ty == TAny() or q.kind == "var_args" for q in m.params)
    return m.name == "__exit__" and m.cls.module in dynamic and plain


def exit_takes_three(m: Meth, dynamic: dict[str, bool]) -> bool:
    """Whether the C++ exit_ takes the class and the traceback too, not the exception alone."""
    if m.is_virtual or exit_takes_anys(m, dynamic) or base_exit(m) is not None:
        return True
    if len(m.params) != 3:
        return False
    used = {v.id for v in collect_vars(m.body)}
    return m.params[0].var.id in used or m.params[2].var.id in used


# -- where locals are declared ----------------------------------------------------------------


@dataclass(frozen=True)
class Step:
    """A statement on the way to one: its id, and which of the blocks of the statement around it holds it."""

    id: int
    block: int


class Place:
    """Where each local of a body is declared: "init" by an assignment, "before" a statement without a value,
    "header" by a loop, "param" as the value parameter of a with; with that statement's id. `run` also marks the
    machine integers (Var.raw) and their loops."""

    def __init__(
        self,
        ranges: Ranges,
        enums: list[Enum],
        params: list[Var],
        generator: bool,
        body: list[Stmt],
        fields: FieldRange | None = None,
    ) -> None:
        self.ranges = ranges
        self.fields = fields
        self.enums = enums
        self.params = params
        self.generator = generator
        self.body = body
        self.given = {v.id: True for v in params}
        self.analysed: Analysis | None = None
        self.alone: Analysis | None = None
        self.stmts: dict[int, Stmt] = {}
        self.vars: dict[int, Var] = {}
        self.paths: dict[int, list[list[Step]]] = {}
        self.decisions: dict[int, tuple[str, int]] = {}
        self.raw_loops: dict[int, bool] = {}
        self.flags: list[tuple[str, int]] = []
        self.walk([], 0, body)
        # a variable with a flag that says whether it is set is one all through the function, as the flag is: declared where
        # that is first given a value
        for s in body:
            match s.s:
                case Assign(f, Expr(e=Leaf("bool", bit))) if bit == 0 and is_set_flag(f.name):
                    self.flags.append((f.name, s.id))
                case _:
                    pass
        if self.flags:
            for i, v in self.vars.items():
                for name, at in self.flags:
                    if name == set_flag(v.name):
                        self.paths[i].append([Step(at, 0)])
                        break
        for i in self.paths:
            self.decisions[i] = self.decide(i)

    def walk(self, path: list[Step], block: int, body: list[Stmt]) -> None:
        for s in body:
            self.stmts[s.id] = s
            here = path + [Step(s.id, block)]
            for v in own_vars(s):
                if not v.is_global and v.id not in self.given:
                    self.vars[v.id] = v
                    self.paths.setdefault(v.id, []).append(here)
            for i, b in enumerate(sub_blocks(s)):
                self.walk(here, i, b)

    def shared(self, paths: list[list[Step]]) -> tuple[int, bool]:
        """The deepest statement all paths share, or the first sibling where they part; and whether later siblings use
        the variable too."""
        first = paths[-1]
        k = 0
        while all(k < len(p) for p in paths):
            steps = [p[k] for p in paths]
            if any(t != steps[0] for t in steps):
                if all(t.block == steps[0].block for t in steps):
                    return (min([t.id for t in steps]), True)
                return (first[k - 1].id, True)
            k += 1
        return (first[k - 1].id, False)

    def in_loop(self, path: list[Step], at: int) -> bool:
        """Whether the statement `at` of the path is in a loop's body."""
        for t in path:
            if t.id == at:
                return False
            match self.stmts[t.id].s:
                case While() | ForRange() | ForList() | ForIter():
                    return True
                case _:
                    pass
        return False

    def decide(self, i: int) -> tuple[str, int]:
        how, at = self.first_place(i)
        # (in a function with a flag, whatever a loop's body has set on some paths alone where it is read)
        if how == "before" and self.flags and self.in_loop(self.paths[i][-1], at):
            return ("before", self.flags[0][1])
        return (how, at)

    def first_place(self, i: int) -> tuple[str, int]:
        at, parted = self.shared(self.paths[i])
        match self.stmts[at].s:
            case Assign(v, _) if v.id == i:
                return ("init", at)
            case Unpack(vs, _) if any(v.id == i for v in vs):
                return ("init", at)
            case ForRange(v) | ForList(v) if v.id == i and not parted:
                return ("header", at)
            case With(_, t) if t is not None and t.id == i and not parted:
                return ("param", at)
            case _:
                return ("before", at)

    # -- machine integers --

    def analysis(self) -> Analysis:
        if self.analysed is None:
            made = Analysis(self.ranges, self.enums, lambda line, col: "", self.params, self.body, self.fields)
            self.analysed = made
            return made
        return self.analysed

    def range_of(self, x: Expr) -> Range | None:
        found = self.analysis().walk.exprs
        return found[id(x)].info.range if id(x) in found else None

    def is_word(self, x: Expr) -> bool:
        r = self.range_of(x)
        return r is not None and r.within(self.ranges.word_lo, self.ranges.word_hi)

    def own_loop(self, i: int, t: Step) -> bool:
        match self.stmts[t.id].s:
            case ForRange(v):
                return v.id == i
            case _:
                return False

    def written_there(self, i: int, s: Stmt) -> bool:
        match s.s:
            case Assign(v, _) | AugLocal(v, _, _) | ForList(v) | ForIter(v):
                return v.id == i
            case Unpack(vs, _):
                return any(v.id == i for v in vs)
            case With(_, t) if t is not None:
                return t.id == i
            case _:
                return False

    def keeps_words(self, start: Expr, stop: Expr, step: int) -> bool:
        """Whether the values stay machine integers up to the stop, one past the last by a step; or, outside a
        generator, only a loop of 2**46 steps or more passes them."""
        first = self.range_of(start)
        last = self.range_of(stop)
        far = abs(step) * LONG_LOOP
        lo = self.ranges.word_lo - 1
        hi = self.ranges.word_hi + 1
        if step > 0:
            if last is not None and last.hi.inf == 0 and last.hi.n <= hi:
                return True
            return not self.generator and first is not None and first.hi.inf == 0 and hi - first.hi.n >= far
        if last is not None and last.lo.inf == 0 and last.lo.n >= lo:
            return True
        return not self.generator and first is not None and first.lo.inf == 0 and first.lo.n - lo >= far

    def starts_as_word(self, i: int) -> bool:
        """Whether every range() loop over the variable counts machine integers."""
        if not self.ranges.ints.big:
            return True
        for s in self.stmts.values():
            match s.s:
                case ForRange(v, start, stop, step) if v.id == i:
                    match start.e:
                        case Call(CBuiltin(Builtin("range_last")), [a, z, *_]):
                            # reversed(range(a, z, k))
                            fits = not self.generator or (self.is_word(a) and self.is_word(z))
                        case _:
                            fits = self.is_word(start) and self.keeps_words(start, stop, step)
                    if not fits:
                        return False
                case _:
                    pass
        return True

    def is_counter(self, i: int) -> bool:
        """A range() counter: only ever the target of range() loops, used only inside them, none of them in another."""
        paths = self.paths[i]
        loops = [len([t for t in p if self.own_loop(i, t)]) for p in paths]
        if any(n != 1 for n in loops) or any(self.written_there(i, self.stmts[p[-1].id]) for p in paths):
            return False
        return self.starts_as_word(i)

    def add_loops(self, i: int) -> None:
        for at, s in self.stmts.items():
            match s.s:
                case ForRange(v) if v.id == i:
                    self.raw_loops[at] = True
                case _:
                    pass

    def only_assigned(self) -> dict[int, bool]:
        """The variables with a definition, and whether `=` and `op=` are all of them."""
        out: dict[int, bool] = {}
        for s in self.stmts.values():
            others: list[Var] = []
            match s.s:
                case Assign(v, _):
                    out[v.id] = out.get(v.id, True)
                case AugLocal(v, op, _):
                    if op in WORD_OPS:
                        out[v.id] = out.get(v.id, True)
                case Unpack(vs, _):
                    others = vs
                case ForRange(v) | ForList(v) | ForIter(v):
                    others = [v]
                case With(_, t) | Yield(_, t) | YieldFrom(_, t) | Await(_, t) | Raise(_, t):
                    others = one(t)
                case _:
                    pass
            for w in others:
                out[w.id] = False
        return out

    def run(self) -> None:
        for i, v in self.vars.items():
            if v.ty == TInt() and self.is_counter(i):
                v.raw = True
                self.add_loops(i)
        if not self.ranges.ints.big:
            return
        assigned = self.only_assigned()
        words: dict[int, Info] | None = None
        for i, v in self.vars.items():
            if not v.raw and v.ty == TInt() and not v.boxed and v.forward_flag is None and assigned.get(i, False):
                if words is None:
                    words = {r.var.id: r.info for r in self.analysis().locals}
                info = words.get(i)
                if info is not None and info.held == WORD and (self.ranges.small(info.range) or self.by_itself(v)):
                    v.raw = True

    def by_itself(self, v: Var) -> bool:
        """Whether the body alone, without the ranges of the program's fields, says that the local is a machine integer: one
        past the small ints makes a big int where an int is wanted, which Effects knows of these alone."""
        if self.alone is None:
            self.alone = Analysis(self.ranges, self.enums, lambda line, col: "", self.params, self.body)
        return any(r.var is v and r.info.held == WORD for r in self.alone.locals)


# -- generators -------------------------------------------------------------------------------


@dataclass(eq=False)
class Made:
    """A call that makes a generator of a known function, with the arguments that function takes."""

    func: Func
    args: list[Expr]
    order: list[int]


def nothing_to_evaluate(x: Expr) -> bool:
    match x.e:
        case Local() | Leaf("self") | Call(CBuiltin(Builtin("class_object")), []):
            return True
        case _:
            return False


def generator_of(m: Meth) -> Func | None:
    """The generator function a method no subclass overrides only calls."""
    if len(m.overrides) > 0 or len(m.body) != 1:
        return None
    match m.body[0].s:
        case Return(r) if r is not None:
            match r.e:
                case Call(CFunc(f), _) if f.generator:
                    return f
                case Call(CGeneric(f, _), _) if f.generator and f.name == generic_of(m.cls).name + "_" + m.name:
                    return f  # (its own, not a function of the module, which may be private to it)
                case _:
                    return None
        case _:
            return None


def direct_gen(g: Expr) -> Made | None:
    match g.e:
        case Call(CFunc(f) | CGeneric(f, _), args, order) if f.generator:
            return Made(f, args, order)
        case Call(CMethod(m), args, order):
            made = generator_of(m)
            if made is None:
                return None
            if m.static and len(args) > 0:
                # its function takes no receiver
                return Made(made, args[1:], [i - 1 for i in order if i != 0]) if nothing_to_evaluate(args[0]) else None
            return Made(made, args, order)
        case _:
            return None


def has_yield(body: list[Stmt]) -> bool:
    """Whether a block suspends somewhere."""
    for s in body:
        if isinstance(s.s, (Yield, YieldFrom, Await)) or any(has_yield(b) for b in sub_blocks(s)):
            return True
    return False


class Closes:
    """Whether closing a generator can run code of the program."""

    def __init__(self) -> None:
        self.seen: dict[str, bool] = {}

    def of(self, f: Func) -> bool:
        key = func_key(f)
        if not f.generator or key in self.seen:
            return False
        self.seen[key] = True
        return self.block(f.body)

    def block(self, body: list[Stmt]) -> bool:
        # (a statement, then those inside it: what is seen first has the answer)
        return any(self.region(s) or any(self.block(b) for b in sub_blocks(s)) for s in body)

    def given(self, g: Expr) -> bool:
        made = direct_gen(g)
        return made is None or self.of(made.func)

    def region(self, s: Stmt) -> bool:
        match s.s:
            case Try(b, hs, o, final):
                names = [c.name for h in hs for c in h.classes if c.builtin]
                if len(final) == 0 and "BaseException" not in names and "GeneratorExit" not in names:
                    return False
                return any(has_yield(x) for x in [b, o, final] + [h.body for h in hs])
            case With(_, _, _, _, b):
                return has_yield(b)
            case ForIter(_, g, b):
                return has_yield(b) and self.given(g)
            case YieldFrom(g):
                return self.given(g)
            case Await(g) if isinstance(g.ty, TCoro):
                return self.given(g)
            case _:
                return False


def gen_closes(f: Func) -> bool:
    return Closes().of(f)


# -- the order of a module's definitions ------------------------------------------------------


def add_made(x: Expr, out: list[Func]) -> None:
    made = direct_gen(x)
    if made is not None:
        out.append(made.func)
    for y in children(x):
        add_made(y, out)


def add_gens(body: list[Stmt], out: list[Func]) -> None:
    """The generators a body makes."""
    for s in body:
        for x in stmt_exprs(s):
            add_made(x, out)
        for b in sub_blocks(s):
            add_gens(b, out)


class GeneratorOrder:
    """Each generator after those it makes, as far as it can be; `deferred`: those that make one defined after them."""

    def __init__(self, gens: list[Func]) -> None:
        self.gens = {f.index: f for f in gens}
        self.met: dict[int, bool] = {}
        self.made: dict[int, list[Func]] = {}
        self.order: list[Func] = []
        self.deferred: list[Func] = []
        for f in gens:
            out: list[Func] = []
            add_gens(f.body, out)
            self.made[f.index] = out
        for f in gens:
            self.place(f)
        at = {f.index: i for i, f in enumerate(self.order)}
        self.deferred = [f for f in self.order if any(at.get(g.index, -1) > at[f.index] for g in self.made[f.index])]

    def place(self, f: Func) -> None:
        if f.index not in self.met:
            self.met[f.index] = True
            for g in self.made[f.index]:
                if g.index in self.gens:
                    self.place(self.gens[g.index])
            self.order.append(f)


class ClassOrder:
    """Each class after its base and the classes of its value fields. `cycle`: one of two that contain each other."""

    def __init__(self, classes: list[Cls], all_classes: list[Cls]) -> None:
        self.inside = {c.index: True for c in classes}
        self.all = all_classes
        self.visiting: dict[int, bool] = {}
        self.order: list[Cls] = []
        self.cycle: Cls | None = None
        for c in classes:
            if self.cycle is None:
                self.place(c)

    def add_classes(self, t: Ty, out: list[Cls]) -> None:
        match t:
            case TClass(i):
                c = self.all[i]
                if not c.builtin:
                    for u in c.targs:
                        self.add_classes(u, out)
                    out.append(generic_of(c))
            case TList(u) | TTupleOf(u) | TOptional(u) | TIter(u) | TSet(u) | TFrozenSet(u):
                self.add_classes(u, out)
            case TTuple(ts) | TUnion(ts):
                for u in ts:
                    self.add_classes(u, out)
            case TDict(k, v) | TDictView(_, k, v):
                self.add_classes(k, out)
                self.add_classes(v, out)
            case TFunc(params, r):
                self.add_classes(r, out)
                for u in params:
                    self.add_classes(u, out)
            case _:
                pass

    def needs(self, c: Cls) -> list[Cls]:
        out: list[Cls] = []
        if c.base is not None and generic_of(c.base).index in self.inside:
            out.append(generic_of(c.base))
        for f in c.fields:
            held: list[Cls] = []
            self.add_classes(f.ty, held)
            held.reverse()
            out += [d for d in held if d.value and d.index in self.inside]
        return out

    def place(self, c: Cls) -> None:
        if any(c is d for d in self.order):
            return
        if c.index in self.visiting:
            self.cycle = c
            return
        self.visiting[c.index] = True
        for d in self.needs(c):
            self.place(d)
            if self.cycle is not None:
                return
        self.order.append(c)


# -- names ------------------------------------------------------------------------------------

GENERATOR_MEMBERS = ("next", "state", "sent", "returned", "type")


def func_cpp(f: Func) -> str:
    """A function's C++ name (Context.func_cname)."""
    if f.cpp_name is not None:
        return f.cpp_name
    # (a generator is a struct of its name, which would hide these members of its base in it)
    return escape(f.name) if f.generator and f.name in ("sent", "returned", "close_dropped") else cpp(f.name)


def member_clash(f: Func) -> Var | None:
    """The first local of a generator with the C++ name of a member of its struct, or of the struct: by their ids, then the
    parameters."""
    params = [q.var for q in f.params]
    given = {v.id: True for v in params}
    found = [v for v in collect_vars(f.body) if v.id not in given]
    own = func_cpp(f)
    for v in sorted(found, key=lambda v: v.id) + params:
        if v.cpp_name == own or v.cpp_name in GENERATOR_MEMBERS:
            return v
    return None


def unique_generator_locals(p: Program, f: Func) -> None:
    """Gives a generator's variables of one C++ name and different names or types, which are fields of its struct, C++
    names of their own."""
    if not f.generator:
        return
    variables = [q.var for q in f.params] + sorted(collect_vars(f.body), key=lambda v: v.id)
    used = {v.cpp_name: True for v in variables}
    used[func_cpp(f)] = True
    # (the struct's own members)
    seen = {n: ("", "", False, False) for n in [func_cpp(f), "next", "state", "sent", "returned", "type"]}
    for v in variables:
        key = (v.name, ty_key(p, v.ty), v.raw, v.boxed)
        first = seen.get(v.cpp_name)
        if first is None:
            seen[v.cpp_name] = key
        elif first != key:
            i = 1
            while join(v.cpp_name, str(i)) in used:
                i += 1
            v.cpp_name = join(v.cpp_name, str(i))
            used[v.cpp_name] = True
            seen[v.cpp_name] = key


def name_clash(m: Module, classes: list[Cls]) -> tuple[str, Loc] | None:
    """Two of a module's definitions with one C++ name: the name, and the place of the later one in the order of the C++."""
    defined: list[tuple[str, Loc]] = [(cpp(e.name), start(e.loc)) for e in m.enums]
    for item in m.items:
        if isinstance(item, Const):
            defined.append((cpp(item.name), Loc(item.value.line, item.value.col, item.value.line, item.value.col)))
    defined += [(cpp(c.name), start(c.loc)) for c in classes]
    order = GeneratorOrder([g for g in m.funcs if g.generator]).order
    for f in order + [g for g in m.funcs if not g.generator]:
        defined.append((func_cpp(f), Loc(f.line, f.col, f.line, f.col)))
    seen: dict[str, bool] = {}
    for name, loc in defined:
        if name in seen:
            return (name, loc)
        seen[name] = True
    return None


def start(at: tuple[int, int]) -> Loc:
    return Loc(at[0], at[1], at[0], at[1])
