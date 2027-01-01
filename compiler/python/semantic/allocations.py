# SPDX-License-Identifier: MIT
"""What allocates (compiler/ocaml/src/semantic/effects.ml, "@noalloc", where the rules are explained): each function's first site
that breaks a @noalloc claim, whether a collection may run while it does (a step), and where a thread may stop.

`effects` and `escape` have run. The claims themselves are in claims.py."""

from __future__ import annotations

from collections.abc import Callable

from hir.callgraph import (
    NFunc,
    NMeth,
    Node,
    NSet,
    NVirtual,
    Readers,
    Worklist,
    dispatch,
    func_id,
    func_key,
    meth_id,
    meth_key,
    nothing,
)
from hir.hir import (
    Arith,
    Assign,
    AugField,
    AugIndex,
    AugLocal,
    Await,
    BaseInit,
    BoundMethod,
    Builtin,
    Call,
    Callee,
    CallValue,
    CBuiltin,
    CCtor,
    CFunc,
    CGeneric,
    CGenericMethod,
    Chain,
    Closure,
    Cls,
    CMethod,
    Comp,
    Compare,
    CSuper,
    Expr,
    FieldRec,
    ForIter,
    ForList,
    Format,
    ForRange,
    Func,
    FuncRef,
    GenericRef,
    IfExp,
    Index,
    Items,
    ListLit,
    Local,
    Meth,
    Neg,
    Operator,
    Param,
    Raise,
    Return,
    SetField,
    SetIndex,
    Stmt,
    TAny,
    TArray,
    TBool,
    TByteArray,
    TBytes,
    TClass,
    TDict,
    TDictView,
    TEnum,
    Test,
    TFixed,
    TFloat,
    TFrozenSet,
    TFunc,
    TGen,
    TInt,
    TIter,
    TList,
    TLiteral,
    TNone,
    Try,
    TSet,
    TStr,
    TTuple,
    TTupleOf,
    TUnion,
    TVar,
    Ty,
    Unsafe,
    Var,
    While,
    Widen,
    With,
    Yield,
    YieldFrom,
    children,
    ctor_meth,
    exists_expr,
    find_method,
    generic_of,
    is_default_text,
    stmt_blocks,
    stmt_exprs,
    sub_blocks,
)
from semantic.effects import FOLDING, KEY_DUNDERS, Effects, chain_dunders, compare_dunders
from semantic.escape import Escape
from semantic.range_walk import Analysis, Text
from semantic.ranges import WORD, Range, Ranges, no_range, show_bound

FUNCTION_VALUE = "makes a function value, which allocates"
DYNAMIC = "runs a dynamic operation, which may do anything"

# The built-ins and the runtime's functions whose int is no new big one: a container holds it already, or it is always small
HELD_OR_SMALL = [
    "len", "ord", "enum_value", "range_last", "generator_op", "job_op", "any_get", "narrow", "dynamic_to", "dynamic",
    "reflect",
]  # fmt: skip
HELD_METHODS = ["find", "rfind", "index", "rindex", "count", "pop", "get", "setdefault"]
HELD_FUNCTIONS = [
    "std::get", "tuple_index", "free_var", "overload_member", "min_of", "max_of", "list_min", "list_max", "list_min_or",
    "list_max_or", "list_min_by", "list_max_by", "min_by", "max_by", "pop_u64", "get_u64", "setdefault_u64", "Int",
    "len_result", "id_of", "hash_u64", "hash_i64", "int_bit_length", "int_bit_count", "int_text", "sys::getrecursionlimit",
    "heap::live_bytes", "heap::used_bytes", "heap::collections", "heap::shared_bytes", "heap::shared_collections",
    "enum_bit_count_", "py_index", "py_count", "index_u64", "count_u64", "unicode_error_start", "unicode_error_end",
    "traceback_lineno", "math::frexp_exponent", "ffi::size_of", "ffi::size_of_type", "ffi::offset", "ffi::length",
    "ffi::buffer_length", "ffi::distance", "time::perf_counter_ns", "time::time_ns",
]  # fmt: skip
# The runtime's functions that call a key function under a frame of slots
KEYED = [
    "snakehead::sorted_by", "snakehead::list_min_by", "snakehead::list_max_by", "snakehead::min_by", "snakehead::max_by",
]  # fmt: skip


# The runtime's functions that compare the elements of their first argument
SEARCHES = ["snakehead::py_contains", "snakehead::py_remove", "snakehead::py_index", "snakehead::py_count"]


def site(at: tuple[int, int], root: str) -> Unsafe:
    return Unsafe(at, [], at, root)


def via(at: tuple[int, int], name: str, u: Unsafe) -> Unsafe:
    """A call of what is unsafe for u."""
    return Unsafe(at, [name] + u.path, u.root_at, u.root)


def describe(u: Unsafe) -> str:
    """What the site does, after "this"."""
    if len(u.path) == 0:
        return u.root
    return f"calls {', which calls '.join(u.path)}, which {u.root} (line {u.root_at[0]})"


def meth_name(m: Meth) -> str:
    return f"{m.cls.name}.{m.name}"


def place(x: Expr) -> tuple[int, int]:
    return (x.line, x.col)


def all_overrides(m: Meth) -> list[Meth]:
    """What a call of the method may dispatch to beside it."""
    out: list[Meth] = []
    for o in m.overrides:
        out.append(o)
        out += all_overrides(o)
    return out


def factory_allocates(f: FieldRec) -> str:
    match f.ty:
        case TList():
            what = "list"
        case TDict():
            what = "dict"
        case TSet():
            what = "set"
        case TTuple():
            what = "tuple"
        case _:
            what = "value"
    return f"allocates a {what} (the default_factory of field {f.name})"


def made_without_body(m: Meth) -> str:
    """What a method the compiler writes, which has no body here, makes: a text method its text."""
    texts = m.result == TStr() and m.name in ("__str__", "__repr__", "__format__")
    return "allocates a str" if texts and not m.host and len(m.body) == 0 else ""


def operator_makes(t: Ty) -> str:
    """What an operator that gives a value of the type makes: a number's nothing here (an int's is asked apart, and a type
    parameter's), nor a tuple's of fixed length, a value."""
    match t:
        case TStr():
            return "allocates a str"
        case TBytes():
            return "allocates a bytes"
        case TByteArray():
            return "allocates a bytearray"
        case TArray():
            return "allocates an array"
        case TList():
            return "allocates a list"
        case TTupleOf():
            return "allocates a tuple"
        case TDict():
            return "allocates a dict"
        case TSet():
            return "allocates a set"
        case TFrozenSet():
            return "allocates a frozenset"
        case TInt() | TFloat() | TBool() | TNone() | TFixed() | TEnum() | TTuple() | TVar():
            return ""
        case TLiteral(b, _):
            return operator_makes(b)
        case _:
            return "may allocate"


def grows(t: Ty) -> str:
    """What x op= y does: some containers grow in place, the others are made anew."""
    match t:
        case TList():
            return "grows a list, which can allocate"
        case TByteArray():
            return "grows a bytearray, which can allocate"
        case TArray():
            return "grows an array, which can allocate"
        case TDict():
            return "grows a dict, which can allocate"
        case _:
            return operator_makes(t)


def generated_init(c: Cls) -> Cls | None:
    """The dataclass whose generated __init__ makes an object of c."""
    k: Cls | None = generic_of(c)
    while k is not None:
        if any(m.name == "__init__" for m in k.methods):
            return None
        if k.dataclass:
            return k
        k = None if k.base is None else generic_of(k.base)
    return None


def is_int_result(t: Ty) -> bool:
    match t:
        case TInt() | TLiteral(TInt(), _):
            return True
        case _:
            return False


def held_or_small(b: Builtin) -> bool:
    if b.op in HELD_OR_SMALL:
        return True
    if b.op == "hash":  # (of a str, a tuple or an object it is of 64 bits: a big int above 62)
        return isinstance(b.of, (TInt, TFloat, TBool, TFixed))
    if b.op != "runtime":
        return False
    if b.form == "method":
        return b.cpp in HELD_METHODS
    return b.form == "function" and b.cpp.removeprefix("snakehead::").split("<")[0] in HELD_FUNCTIONS


def makes_int(x: Expr) -> bool:
    """The operations that make a new int; not one that gives an int there is, nor a constant expression."""
    match x.e:
        case Arith() | Neg():
            return is_int_result(x.ty) and not FOLDING.folds(x)
        case Widen(y):
            return is_int_result(x.ty) and not is_int_result(y.ty)
        case Call(CBuiltin(Builtin("divmod", _, TInt())), _):
            return True
        case Call(CBuiltin(b), _):
            return is_int_result(x.ty) and not held_or_small(b)
        case Call(CFunc(f), _) if f.host:
            return is_int_result(x.ty)
        case _:
            return False


def of_float(x: Expr) -> bool:
    """An int of a float, of which there is a form that makes none."""
    match x.e:
        case Call(CBuiltin(b), _):
            named = b.cpp in ("snakehead::math::floor", "snakehead::math::ceil", "snakehead::math::trunc")
            return b.op in ("float_to_int", "round") or (b.form == "function" and named)
        case _:
            return False


def big_why(r: Range) -> str:
    if r.full():
        bounds = f"[{show_bound(r.lo)}, {show_bound(r.hi)}]"
        return f"may make an int outside the small range ({bounds}), a big int, which allocates"
    why = "no rule gives it one" if r.why == "" else r.why
    return f"makes an int that has no range ({why}), which may be a big int, which allocates"


# The constraints that are numbers; the last is of what may be an int or a float (Read_params.numeric_mark)
NUMBERS = ["int", "float", "bool", "$numeric"]

# The functions of the system that may wait, for a pipe's other end, a terminal, a disk or another thread (Ffi.waiting)
SYSTEM_WAITS = [
    f"ffi_fn_snakehead_system_{n}_"
    for n in [
        "sys_open",
        "sys_open_as",
        "sys_close",
        "sys_read",
        "sys_read_to",
        "sys_read_on",
        "sys_write_fd",
        "sys_fsync",
        "sys_truncate",
        "sys_listdir",
        "sys_copy",
        "sys_rmtree",
        "file_write",
        "file_put",
        "file_flush",
        "file_close",
        "file_pending",
        "random_fill",
        "random_settle",
        "random_seek",
        "random_put",
        "child_start",
        "child_sleep",
        "child_ready",
    ]
]


def program_wrapper(cpp: str) -> bool:
    """A C function of the program's (snakehead.ffi), whose every call is a wait."""
    return cpp.startswith("ffi_fn_") and not cpp.startswith("ffi_fn_snakehead_system_")


def boxed_anew(t: Ty) -> bool:
    """What dynamic code makes an object of, to store as Any."""
    match t:
        case TTuple() | TList(TTuple()) | TFunc() | TGen() | TIter():
            return True
        case TUnion(ts):
            return any(boxed_anew(u) for u in ts)
        case _:
            return False


def printed_plainly(t: Ty) -> bool:
    """Numbers, strs and Enum members are written as they are; the text of anything else may be made first."""
    match t:
        case TInt() | TFloat() | TBool() | TStr() | TNone() | TFixed() | TEnum():
            return True
        case TLiteral(b, _):
            return printed_plainly(b)
        case _:
            return False


def is_hashed(t: Ty) -> bool:
    return isinstance(t, (TDict, TDictView, TSet, TFrozenSet))


# -- a host's span parameters (host_spans.ml) -------------------------------------------------


def is_span(p: Param) -> bool:
    """A `T | list[T]` or *args parameter, a std::span in the host's C++."""
    match p.ty:
        case TTupleOf():
            return p.kind == "var_args"
        case TUnion((TList(t), u)) if t == u:
            return True
        case TUnion((u, TList(t))) if t == u:
            return True
        case _:
            return False


def span_items(x: Expr) -> list[Expr]:
    """The values a span argument's expression writes out, or itself."""
    match x.e:
        case Items(items, packed) if packed:
            return items
        case Test("to_union", y):
            match y.e:
                case ListLit(items):
                    return items
                case _:
                    return [y]
        case _:
            return [x]


def evaluated(c: Callee, args: list[Expr]) -> list[Expr]:
    """The expressions of a call's arguments that run: of a span's, its items (no tuple or list is made)."""
    before = 0
    params: list[Param] = []
    match c:
        case CFunc(f) if f.host:
            params = f.params
        case CMethod(m) | CSuper(m) if m.host:
            params = m.params
            before = 1
        case CCtor(k):
            made = find_method(k, "__init__")
            if made is not None and made.host:
                params = made.params
        case _:
            pass
    if not any(is_span(p) for p in params):
        return args
    out: list[Expr] = []
    for i, x in enumerate(args):
        if i < before or not is_span(params[i - before]):
            out.append(x)
        else:
            out += span_items(x)
    return out


# -- the program ------------------------------------------------------------------------------


class Allocations:
    """`text`: a place of a module (its name) in the source, for the reasons a range is missing."""

    def __init__(self, escape: Escape, text: Callable[[str, int, int], str]) -> None:
        self.escape = escape
        self.effects: Effects = escape.effects
        self.p = self.effects.program
        self.text = text
        self.ranges = Ranges(FOLDING.ints)
        self.analysed: dict[str, Analysis] = {}
        # the function looked at: its id and its key, its module, and the type parameters in scope
        self.id = ""
        self.key = ""
        self.module = ""
        self.params: list[Param] = []
        self.body: list[Stmt] = []
        self.constraints: dict[str, list[str]] = {}
        # each function's and method's first site, by id (the methods' that the checker made: the document's)
        self.sites: dict[str, Unsafe] = {}
        for c in self.p.classes:
            if c.dinit is not None and c.dinit.allocation is not None:
                self.sites[meth_id(c.dinit)] = c.dinit.allocation
        self.steps: dict[str, bool] = {}  # those a collection may run in, by key
        self.for_steps = False  # only a callee that is one of them counts, and an int operation does not
        self.stopping: dict[str, bool] = {}  # those a thread may stop in

    # -- the body looked at --

    def look(
        self, id: str, key: str, module: str, params: list[Param], body: list[Stmt], constraints: dict[str, list[str]]
    ) -> None:
        self.id = id
        self.key = key
        self.module = module
        self.params = params
        self.body = body
        self.constraints = constraints

    def look_func(self, f: Func) -> None:
        self.look(func_id(f), func_key(f), f.module, f.params, f.body, f.constraints)

    def look_meth(self, m: Meth) -> None:
        g = generic_of(m.cls)
        bounds = {n: g.constraints[n] for n in g.constraints if n not in m.tparams}
        for n in m.constraints:
            bounds[n] = m.constraints[n]
        self.look(meth_id(m), meth_key(m), m.cls.module, m.params, m.body, bounds)

    def analysis(self) -> Analysis:
        known = self.analysed.get(self.id)
        if known is not None:
            return known
        module = self.module
        text: Text = lambda line, col: self.text(module, line, col)
        made = Analysis(self.ranges, self.p.enums, text, [q.var for q in self.params], self.body)
        self.analysed[self.id] = made
        return made

    def range_of(self, x: Expr) -> Range:
        found = self.analysis().walk.exprs.get(id(x))
        return no_range("not an int expression of this function") if found is None else found.info.range

    def word_local(self, v: Var) -> Range | None:
        """The range of a local held as a machine integer of a word."""
        for r in self.analysis().locals:
            if r.var.id == v.id:
                return r.info.range if r.info.held == WORD else None
        return None

    # -- the sites --

    def func_steps(self, f: Func) -> bool:
        return func_key(f) in self.steps or func_key(f) in self.stopping

    def meth_steps(self, m: Meth) -> bool:
        if meth_key(m) in self.steps or meth_key(m) in self.stopping:
            return True
        if not is_default_text(m):
            return False
        # a default __str__ or __format__ has no body that says what it runs: the __repr__ or __str__ of the program's, its
        # overrides, and those of what a generated one shows
        e = self.effects
        shown = e.default_runs(m) + e.generated_text_runs(m.cls)
        return any(r is not m and self.virtual_steps(r) for r in shown) or any(self.func_steps(f) for f in e.texts.enum_texts(TClass(m.cls.index), True))

    def func_site(self, f: Func) -> Unsafe | None:
        if self.for_steps and not f.host and not self.func_steps(f):
            return None
        return self.sites.get(func_id(f))

    def meth_site(self, m: Meth) -> Unsafe | None:
        if self.for_steps and not m.host and not self.meth_steps(m):
            return None
        known = self.sites.get(meth_id(m))
        made = made_without_body(m)
        return known if known is not None or made == "" else site(m.loc, made)

    def meth(self, at: tuple[int, int], m: Meth) -> Unsafe | None:
        """A call of the method, or of an override of it."""
        for o in [m] + all_overrides(m):
            u = self.meth_site(o)
            if u is not None:
                return via(at, meth_name(o), u)
        return None

    def constructor(self, at: tuple[int, int], c: Cls) -> Unsafe | None:
        """What a dataclass's constructor allocates itself: the value of a field outside __init__ that a default_factory
        makes."""
        g = generated_init(c)
        if g is not None:
            for f in g.dfields:
                if not f.init and f.factory is not None:
                    return site(at, factory_allocates(f))
        return None

    def constrained(self, at: tuple[int, int], t: Ty) -> Unsafe | None:
        """An operation on values of a constrained type parameter does what it does for each of the constraints."""
        match t:
            case TVar(n):
                names = self.constraints.get(n, [])
                if any(c not in NUMBERS for c in names):
                    return site(at, f"allocates a str where {n} is str")
                if "int" in names and not self.for_steps:
                    why = f"makes an int that has no range where {n} is int"
                    return site(at, f"{why}, which may be a big int, which allocates")
                return None
            case _:
                return None

    def big_int(self, x: Expr) -> Unsafe | None:
        """An operation that makes a big int where its result leaves the small range."""
        if self.for_steps or not makes_int(x):
            return None
        r = self.range_of(x) if is_int_result(x.ty) else no_range("")
        if self.ranges.small(r):
            return None
        if of_float(x):
            form = "a fixed-width conversion right around it, i32(...), makes none"
            return site(place(x), f"makes an int of a float, which may be a big int, which allocates ({form})")
        return site(place(x), big_why(r))

    def boxed_local(self, x: Expr) -> Unsafe | None:
        """A read, as an int of any size, of a local held as a machine integer whose range goes past the small ints."""
        match x.e:
            case Local(v) if v.ty == TInt():
                r = self.word_local(v)
                if r is None or self.ranges.small(r):
                    return None
                bounds = f"[{show_bound(r.lo)}, {show_bound(r.hi)}]"
                what = f"makes a big int, which allocates, of `{v.name}`, held as a machine integer"
                return site(place(x), f"{what} whose range ({bounds}) goes past the small ints")
            case _:
                return None

    def first_boxed(self, xs: list[Expr]) -> Unsafe | None:
        for x in xs:
            u = self.boxed_local(x)
            if u is not None:
                return u
        return None

    def boxed_in(self, x: Expr) -> Unsafe | None:
        """What an expression takes as an int."""
        match x.e:
            case IfExp(_, then, orelse):
                return self.first_boxed([then, orelse])
            case Call(c, xs):
                match c:
                    case CFunc(f) | CGeneric(f, _):
                        takes = not f.host
                    case CMethod(m) | CGenericMethod(m) | CSuper(m):
                        takes = not m.host
                    case CCtor(k):
                        takes = not k.host
                    case CBuiltin(b):
                        least = b.cpp.startswith("snakehead::min") or b.cpp.startswith("snakehead::max")
                        takes = b.form == "method" or (b.form == "function" and least)
                return self.first_boxed(xs) if takes else None
            case _:
                return None

    def boxed_by(self, s: Stmt) -> Unsafe | None:
        match s.s:
            case SetField() | SetIndex() | Return():
                return self.first_boxed(stmt_exprs(s))
            case Assign(v, x) if self.word_local(v) is None:
                return self.boxed_local(x)
            case _:
                return None

    def range_makes(self, s: Stmt) -> bool:
        """Whether a loop over a range may give ints past the small ones, which its own step makes."""
        match s.s:
            case ForRange(_, a, b, step):
                if not self.ranges.small(self.range_of(a)):
                    return True
                return not (self.ranges.small(self.range_of(b)) or abs(step) < 1 << 32)
            case _:
                return False

    def aug(self, s: Stmt, t: Ty) -> Unsafe | None:
        """What x op= y does to a value of the type."""
        at = (s.line, s.col)
        grown = grows(t)
        if grown != "":
            return site(at, grown)
        if is_int_result(t) and not self.for_steps:
            found = self.analysis().walk.augs.get(s.id)
            r = no_range("") if found is None else found.info.range
            if not self.ranges.small(r):
                return site(at, big_why(r))
        return self.constrained(at, t)

    def dunders(self, at: tuple[int, int], names: list[str], classes: list[Cls]) -> Unsafe | None:
        """The methods the runtime calls on objects of the classes."""
        for c in classes:
            for n in names:
                for m in self.effects.runtime_dunder(c, n):
                    u = self.meth(at, m)
                    if u is not None:
                        return u
        return None

    def runtime_calls(self, x: Expr) -> Unsafe | None:
        """The methods the runtime calls on the program's objects: __eq__ of a comparison or a search, and with __hash__
        those of keys."""
        at = place(x)
        match x.e:
            case Compare(op, a, _):
                names = compare_dunders(op, a)
                u = self.dunders(at, names, self.effects.classes_for(names, a.ty))
                return self.dunders(at, ["__hash__"], self.effects.hashed_in(a.ty)) if u is None else u
            case Chain(xs, ops):
                for y in xs:
                    u = self.dunders(at, chain_dunders(ops), self.effects.classes_in(y.ty))
                    if u is None:
                        u = self.dunders(at, ["__hash__"], self.effects.hashed_in(y.ty))
                    if u is not None:
                        return u
                return None
            case Index(Expr(ty=TDict()), k):
                return self.dunders(at, KEY_DUNDERS, self.effects.classes_in(k.ty))
            case Call(CBuiltin(Builtin("contains" | "hash")), xs):
                for y in xs:
                    u = self.dunders(at, KEY_DUNDERS, self.effects.classes_in(y.ty))
                    if u is not None:
                        return u
                return None
            case Call(CBuiltin(b), xs) if b.form == "method":
                search = b.cpp in ("index", "count", "remove", "contains")
                if len(xs) > 1 and (search or is_hashed(xs[0].ty)):
                    return self.dunders(at, KEY_DUNDERS, self.effects.classes_in(xs[1].ty))
                return None
            case Call(CBuiltin(b), xs) if b.form == "function" and len(xs) > 0:
                if b.cpp in SEARCHES:
                    return self.dunders(at, ["__eq__"], self.effects.classes_in(xs[0].ty))
                return None
            case _:
                return None

    # -- expressions --

    def exprs(self, xs: list[Expr]) -> Unsafe | None:
        for x in xs:
            u = self.expr(x)
            if u is not None:
                return u
        return None

    def expr(self, x: Expr) -> Unsafe | None:
        u = self.own(x)
        if u is None:
            u = self.runtime_calls(x)
        if u is not None:
            return u
        match x.e:
            case Arith() | Neg():
                u = self.big_int(x)
                return self.constrained(place(x), x.ty) if u is None else u
            case _:
                u = self.boxed_in(x)
                return self.big_int(x) if u is None else u

    def own(self, x: Expr) -> Unsafe | None:
        """What the expressions in it and its own operation do, but for ints and what the runtime calls."""
        inside = children(x)
        what = ""
        match x.e:
            case Call(c, args):
                return self.call(x, c, args)
            case ListLit():
                what = "allocates a list"
            case Items(_, packed) if packed:
                what = "allocates the tuple of *args"
            case Format():
                what = "allocates a str"
            case Arith():
                what = operator_makes(x.ty)
            case Index(a, _) if a.ty == TStr():
                what = "allocates a str"
            case Operator(m, a, b):
                u = self.exprs([a, b])
                return self.meth(place(x), m) if u is None else u
            case Closure() | FuncRef() | GenericRef() | BoundMethod():
                what = FUNCTION_VALUE
            case CallValue(f, args, order):
                inside = [f] + [args[i] for i in order]
                what = "calls a function value, which may do anything"
            case Comp(body):
                return self.block(body)
            case _:
                pass
        u = self.exprs(inside)
        return site(place(x), what) if u is None and what != "" else u

    def call(self, x: Expr, c: Callee, args: list[Expr]) -> Unsafe | None:
        match c:
            case CBuiltin(Builtin("job_submit")) if len(args) > 1 and isinstance(args[1].e, FuncRef):
                # (the function is named, not made into a function value; the job is the allocation)
                args = [args[0]] + args[2:]
            case _:
                pass
        u = self.exprs(evaluated(c, args))
        return self.callee(place(x), c, args) if u is None else u

    def callee(self, at: tuple[int, int], c: Callee, args: list[Expr]) -> Unsafe | None:
        match c:
            case CBuiltin(b):
                if b.op == "print" and any(not printed_plainly(y.ty) for y in args):
                    return site(at, "makes the text it prints, which allocates")
                if b.op == "any_box" and any(boxed_anew(y.ty) for y in args):
                    return site(at, "makes an object of what it stores as Any, which allocates")
                return None if b.allocates is None else site(at, b.allocates)
            case CFunc(f) | CGeneric(f, _):
                if f.generator:
                    return site(at, "creates a generator, which allocates its frame")
                if f.host and isinstance(c, CFunc):
                    does = ""
                    if f.must_be_statement:
                        does = "which can re-enter script code"
                    elif f.allocates:
                        does = "which allocates (@allocates)"
                    elif f.result == TStr():
                        does = "whose str result is copied into a new str"
                    if does != "":
                        return site(at, f"calls the host function {f.name}, {does}")
                u = self.func_site(f)
                return None if u is None else via(at, f.name, u)
            case CMethod(m):
                if m.host and m.allocates:
                    return site(at, f"calls the host method {meth_name(m)}, which allocates (@allocates)")
                if m.host and not m.is_virtual and m.result == TStr():
                    return site(at, f"calls the host method {meth_name(m)}, whose str result is copied into a new str")
                return self.meth(at, m)
            case CGenericMethod(m) | CSuper(m):
                return self.meth(at, m)
            case CCtor(k, _, made):
                if not k.value and made not in self.escape.frame_sites:
                    why = self.escape.heap_reasons.get(made)
                    return site(at, f"allocates a {k.name} object" + ("" if why is None else f" ({why})"))
                u = self.constructor(at, k)
                init = ctor_meth(k)
                return self.meth(at, init) if u is None and init is not None else u

    # -- statements --

    def block(self, body: list[Stmt]) -> Unsafe | None:
        for s in body:
            u = self.stmt(s)
            if u is not None:
                return u
        return None

    def raised(self, x: Expr) -> Unsafe | None:
        """The path that raises: what it allocates does not count; what is not an allocation does."""
        for y in children(x):
            u = self.expr(y)
            if u is not None and ("re-enter" in u.root or "may do anything" in u.root):
                return u
        return None

    def stmt(self, s: Stmt) -> Unsafe | None:
        match s.s:
            case Raise(x):
                return None if x is None else self.raised(x)
            case _:
                pass
        u = self.exprs(stmt_exprs(s))
        if u is None:
            u = self.boxed_by(s)
        return self.stmt_own(s) if u is None else u

    def stmt_own(self, s: Stmt) -> Unsafe | None:
        at = (s.line, s.col)
        match s.s:
            case AugLocal(v):
                return self.aug(s, v.ty)
            case AugField(_, f):
                return self.aug(s, f.ty)
            case AugIndex(o, k):
                match o.ty:
                    case TList(t):
                        return self.aug(s, t)
                    case TDict(_, t):
                        u = self.dunders(at, KEY_DUNDERS, self.effects.classes_in(k.ty))
                        return self.aug(s, t) if u is None else u
                    case _:
                        return None
            case SetIndex(Expr(ty=TDict()), k, _):
                return self.dunders(at, KEY_DUNDERS, self.effects.classes_in(k.ty))
            case ForIter(_, g) if not is_builtin_call(g):
                # (an iterator's own code runs at each item)
                return site(at, "resumes a generator, which may do anything")
            case With(_, _, enter, leave, body):
                u = self.meth(at, enter)
                if u is None:
                    u = self.meth(at, leave)
                if u is None and leave.result == TAny():
                    u = site(leave.loc, DYNAMIC)  # the truth of what it returns
                return self.block(body) if u is None else u
            case BaseInit(m):
                u = self.meth(at, m)
                run = self.effects.base_init_runs(m) if u is None and m.cls.dinit is m else None
                return u if run is None else self.meth(at, run)
            case _:
                for b in stmt_blocks(s):
                    u = self.block(b)
                    if u is not None:
                        return u
                return None

    # -- the steps: whether a collection may run while a function's body does --

    def expr_steps(self, x: Expr) -> bool:
        match x.e:
            case Call(c, _):
                own = self.callee_steps(c)
            case Operator(m):
                own = self.virtual_steps(m)
            case CallValue() | Comp():
                own = True
            case _:
                own = False
        return own or any(self.expr_steps(y) for y in children(x))

    def callee_steps(self, c: Callee) -> bool:
        match c:
            case CFunc(f) | CGeneric(f, _):
                if f.host and isinstance(c, CFunc):
                    return f.must_be_statement
                return not f.generator and self.func_steps(f)
            case CMethod(m) if m.host and m.is_virtual:
                return True  # maybe a script's override
            case CMethod(m) | CGenericMethod(m) | CSuper(m):
                return self.virtual_steps(m)
            case CCtor(k):
                made = ctor_meth(k)
                return self.constructor((0, 0), k) is not None or (made is not None and self.virtual_steps(made))
            case CBuiltin(b):
                if b.op in ("generator_op", "job_op", "job_submit", "dynamic") or (b.form == "method" and b.cpp == "sort_by"):
                    return True
                return b.form == "function" and (b.cpp in KEYED or b.cpp in ("snakehead::collect_for", "snakehead::heap::collect", "snakehead::heap::freeze"))

    def virtual_steps(self, m: Meth) -> bool:
        return any(self.meth_steps(o) for o in [m] + all_overrides(m))

    def stmt_steps(self, s: Stmt) -> bool:
        """Whether a call in the statement reaches one."""
        match s.s:
            case BaseInit(m):
                run = self.effects.base_init_runs(m)
                own = run is not None and self.virtual_steps(run)
            case ForIter() | With() | YieldFrom() | Yield() | Await():
                own = True
            case Try(_, handlers):
                own = len(handlers) > 0
            case _:
                own = False
        if own or any(self.expr_steps(x) for x in stmt_exprs(s)):
            return True
        return any(self.stmt_steps(t) for b in stmt_blocks(s) for t in b)

    def loop_makes(self, s: Stmt) -> bool:
        return self.range_makes(s) or any(self.loop_makes(t) for b in stmt_blocks(s) for t in b)

    def reaches_step(self, s: Stmt) -> bool:
        """(While `for_steps` is on.) A loop that allocates anything, an int too, has a safe point."""
        if self.stmt_steps(s):
            return True
        match s.s:
            case While() | ForRange() | ForList() | ForIter():
                self.for_steps = False
                found = self.stmt(s) is not None or self.loop_makes(s)
                self.for_steps = True
                return found
            case _:
                return self.stmt(s) is not None or any(self.reaches_step(t) for b in stmt_blocks(s) for t in b)

    def body_steps(self) -> bool:
        """The body looked at. (A recursion is a loop.)"""
        if self.key in self.effects.recursive and self.id in self.sites:
            return True
        self.for_steps = True
        found = any(self.reaches_step(s) for s in self.body)
        self.for_steps = False
        return found

    # -- the fixed points --

    def look_at(self, n: Node) -> bool:
        """Whether the node has a body to look at, which it then is."""
        match n:
            case NFunc(f):
                self.look_func(f)
                return not f.host
            case NMeth(m):
                self.look_meth(m)
                return True
            case _:
                return False

    def run(self) -> None:
        roots: list[Node] = []
        reads: list[list[Node]] = []
        for f in self.effects.funcs:
            roots.append(NFunc(f))
        for m in self.effects.meths:
            roots.append(NMeth(m))
        for n in roots:
            out: list[Node] = []
            self.look_at(n)
            self.effects.reads_of(self.body, out)
            reads.append(out)
        graph = dispatch(roots, reads)
        readers = Readers(graph)
        self.find_sites(roots, readers)
        # The fixed point keeps the site it found first; with every one known, the first in source order. All are computed
        # before any is stored: a call's cause stays its callee's site from the fixed point.
        first: dict[str, Unsafe] = {}
        for n in roots:
            if self.look_at(n) and self.id in self.sites:
                u = self.block(self.body)
                if u is not None:
                    first[self.id] = u
        for i in first:
            self.sites[i] = first[i]
        self.find_steps(roots, readers)

    def find_sites(self, roots: list[Node], readers: Readers) -> None:
        work = Worklist(len(roots))

        def evaluate(i: int) -> None:
            if self.look_at(roots[i]) and self.id not in self.sites:
                u = self.block(self.body)
                if u is not None:
                    self.sites[self.id] = u
                    for j in readers.of(i):
                        work.dirty(j)

        work.run(nothing, evaluate)

    def find_steps(self, roots: list[Node], readers: Readers) -> None:
        work = Worklist(len(roots))

        def evaluate(i: int) -> None:
            if self.look_at(roots[i]) and self.key not in self.steps:
                if is_generator(roots[i]) or self.body_steps():
                    self.steps[self.key] = True
                    for j in readers.of(i):
                        work.dirty(j)

        work.run(nothing, evaluate)

    # -- where a thread may stop --

    def func_stops(self, f: Func) -> bool:
        own = func_id(f) in self.sites if f.host or f.generator else self.func_steps(f)
        if f.host and (f.cpp in SYSTEM_WAITS or program_wrapper(f.cpp)):
            return True
        return own or func_key(f) in self.stopping

    def meth_stops(self, m: Meth) -> bool:
        return any(meth_id(o) in self.sites if o.host else self.meth_steps(o) for o in [m] + all_overrides(m))

    def expr_stops(self, x: Expr) -> bool:
        match x.e:
            case Call(CFunc(f) | CGeneric(f, _), _):
                return self.func_stops(f)
            case Call(CMethod(m) | CGenericMethod(m) | CSuper(m), _) | Operator(m):
                return self.meth_stops(m)
            case Call(CCtor(k), _):
                made = ctor_meth(k)
                return made is not None and self.meth_stops(made)
            case Call(CBuiltin(b), _):
                return b.op == "generator_op" or b.waits
            case CallValue() | Comp():
                return True
            case _:
                return False

    def stmt_stops(self, s: Stmt) -> bool:
        match s.s:
            case ForIter() | Yield() | YieldFrom() | Await():
                own = True
            case With(_, _, enter, leave):
                own = self.meth_stops(enter) or self.meth_stops(leave)
            case BaseInit(m):
                own = self.meth_stops(m)
            case _:
                own = False
        if own or s.id in self.effects.polling or any(exists_expr(self.expr_stops, x) for x in stmt_exprs(s)):
            return True
        return any(self.stmt_stops(t) for b in sub_blocks(s) for t in b)

    def node_stops(self, n: Node) -> bool:
        match n:
            case NFunc(f):
                return self.func_stops(f)
            case NMeth(m) | NVirtual(m):
                return self.meth_stops(m)
            case NSet():
                return False

    def body_stops(self, body: list[Stmt], called: list[Node]) -> bool:
        return any(self.stmt_stops(s) for s in body) or any(self.node_stops(n) for n in called)

    def find_stops(self) -> None:
        """In a program with threads the collector of the shared heap stops every thread: at a safe point, at a loop's
        interrupt check, in a wait of the runtime's or an import's."""
        if not self.effects.threads:
            return
        for m in self.p.modules:
            if m.init is not None:
                self.stopping[func_key(m.init)] = True
        # what an operator, a built-in or the runtime calls of the program's too
        called: dict[str, list[Node]] = {}
        for f in self.effects.funcs:
            called[func_key(f)] = []
            self.effects.reads_of(f.body, called[func_key(f)])
        for me in self.effects.meths:
            called[meth_key(me)] = []
            self.effects.reads_of(me.body, called[meth_key(me)])
        again = True
        while again:
            again = False
            for f in self.effects.funcs:
                if func_key(f) not in self.stopping and not f.host and self.body_stops(f.body, called[func_key(f)]):
                    self.stopping[func_key(f)] = True
                    again = True
            for me in self.effects.meths:
                if meth_key(me) not in self.stopping and self.body_stops(me.body, called[meth_key(me)]):
                    self.stopping[meth_key(me)] = True
                    again = True


def is_builtin_call(x: Expr) -> bool:
    match x.e:
        case Call(CBuiltin(), _):
            return True
        case _:
            return False


def is_generator(n: Node) -> bool:
    match n:
        case NFunc(f):
            return f.generator
        case _:
            return False
