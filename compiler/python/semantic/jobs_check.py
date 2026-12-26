# SPDX-License-Identifier: MIT
"""What a job may reach (compiler/ocaml/src/semantic/jobs_check.ml; SPEC.md 5.3 J1, J2): a function given to
InterpreterPoolExecutor.submit() runs on another thread, on a heap of its own, so it and every function and method it may
call must not touch what the caller's thread owns: module variables, constants of a mutable type, the host API in any
form, the random module's one stream, the gc module, another job's submission; and it makes no thread.

The walk follows calls, constructors, methods with their overrides, and the function values the code makes. The runtime
calls some methods itself (__eq__ and __hash__ for a dict, __repr__ for print...), so every dunder method of a class whose
values the job may hold is walked too. Each error names the job's function and the chain of calls down to the site."""

from __future__ import annotations

from hir.hir import (
    Assign,
    AugLocal,
    BaseInit,
    BoundMethod,
    Builtin,
    Call,
    Callee,
    CBuiltin,
    CCtor,
    CFunc,
    CGeneric,
    CGenericMethod,
    Closure,
    Cls,
    CMethod,
    Const,
    ConstRef,
    CSuper,
    Enum,
    Expr,
    ForIter,
    ForList,
    ForRange,
    Func,
    FuncRef,
    GenericRef,
    Local,
    Meth,
    Operator,
    Program,
    Stmt,
    TAny,
    TArray,
    TBool,
    TByteArray,
    TBytes,
    TClass,
    TCoro,
    TDict,
    TDictView,
    TEnum,
    TFixed,
    TFloat,
    TFrozenSet,
    TFunc,
    TGen,
    TInt,
    TIter,
    TJob,
    TList,
    TLiteral,
    TNone,
    TOptional,
    TPlain,
    Try,
    TSet,
    TStr,
    TTuple,
    TTupleOf,
    TType,
    TUnion,
    TVar,
    Ty,
    Unpack,
    Var,
    With,
    children,
    ctor_meth,
    generic_of,
    stmt_exprs,
    sub_blocks,
)
from hir.type_names import ty_name

Place = tuple[int, int]


class JobError(Exception):
    """An error of the program: where, and what."""

    def __init__(self, line: int, col: int, text: str) -> None:
        super().__init__(text)
        self.line = line
        self.col = col
        self.text = text


def is_dunder(name: str) -> bool:
    return len(name) > 4 and name.startswith("__") and name.endswith("__")


def immutable(p: Program, t: Ty) -> bool:
    """Whether a constant of the type may be read from another thread: a number, a str, an Enum, a value struct, a type,
    and tuples, frozensets and unions of them."""
    match t:
        case TInt() | TFloat() | TBool() | TStr() | TBytes() | TNone() | TFixed() | TEnum() | TLiteral() | TType():
            return True
        case TTuple(ts) | TUnion(ts):
            return all(immutable(p, u) for u in ts)
        case TTupleOf(u) | TFrozenSet(u):
            return immutable(p, u)
        case TClass(i):
            return p.classes[i].value and not p.classes[i].host
        case _:
            return False


def assigned_by(s: Stmt) -> list[Var]:
    match s.s:
        case Assign(v, _) | AugLocal(v, _, _) | ForRange(v, _, _, _, _) | ForList(v, _, _) | ForIter(v, _, _):
            return [v]
        case Unpack(vs, _):
            return vs
        case _:
            return []


class Job:
    """The walk from a job's function; `line`: where it is submitted."""

    def __init__(self, p: Program, line: int, root: Func) -> None:
        self.p = p
        self.line = line
        self.root = root
        self.funcs: dict[int, bool] = {}
        self.meths: dict[int, bool] = {}
        self.classes: dict[int, bool] = {}
        self.enums: dict[int, bool] = {}
        # in a module of stdlib/: where the program's code entered it, and by what
        self.entered: tuple[Place, str] | None = None
        # the names of the modules of stdlib/ as Python has them, by their C++ names
        self.library = {m.name: m.python_name or m.name for m in p.modules if "stdlib/" in m.path}

    def enter(self, module: str, at: Place, name: str) -> bool:
        """Notes that the program's code enters stdlib/ here, if it does; the caller calls leave() after the walk."""
        if self.entered is not None or module not in self.library:
            return False
        self.entered = (at, f"{self.library[module]}.{name}")
        return True

    def leave(self, entered: bool) -> None:
        if entered:
            self.entered = None

    def fail(self, path: list[str], at: Place, what: str) -> None:
        ends = "a job runs on another thread and reaches nothing of the caller's"
        if self.entered is not None:
            (line, col), name = self.entered
            who = f"{self.root.name}, which runs as a job (submit() at line {self.line}), uses {name}"
            raise JobError(line, col, f"{who}, which a job cannot use yet (it {what}): {ends}")
        chain = "" if len(path) < 2 else f" (through {', '.join(path[1:])})"
        who = f"{self.root.name}, which runs as a job (submit() at line {self.line}), {what}{chain}"
        raise JobError(at[0], at[1], f"{who}: {ends}")

    # -- what runs --

    def func(self, path: list[str], f: Func) -> None:
        if f.index in self.funcs:
            return
        self.funcs[f.index] = True
        if f.host:
            return
        inside = path + [f.name]
        at = (f.line, f.col)
        self.block(inside, f.body)
        for x in f.params:
            self.ty(inside, at, x.ty)
        self.ty(inside, at, f.result)

    def meth(self, path: list[str], at: Place, m: Meth, implicit: bool = False) -> None:
        entered = self.enter(m.cls.module, at, m.cls.name)
        self.meth_inside(path, at, m, implicit)
        self.leave(entered)

    def meth_inside(self, path: list[str], at: Place, m: Meth, implicit: bool) -> None:
        name = f"{m.cls.name}.{m.name}"
        if m.host:
            self.fail(path, at, f"{'may call (implicitly)' if implicit else 'calls'} {name} of a host class")
        if m.index in self.meths:
            return
        self.meths[m.index] = True
        inside = path + [name + " (implicitly)" if implicit else name]
        self.block(inside, m.body)
        for x in m.params:
            self.ty(inside, m.loc, x.ty)
        self.ty(inside, m.loc, m.result)
        for over in m.overrides:
            self.meth(path, at, over, implicit)

    def callee(self, path: list[str], at: Place, c: Callee) -> None:
        match c:
            case CFunc(f) if f.module == "_snakehead_log" and f.name == "_deliver":
                pass   # a log call's way to a sink of the program's: the runtime does not give it a job's records
            case CFunc(f) | CGeneric(f, _):
                if f.host:
                    self.fail(path, at, f"calls the host function {f.name}")
                entered = self.enter(f.module, at, f.name)
                self.func(path, f)
                self.leave(entered)
            case CMethod(m) | CGenericMethod(m, _) | CSuper(m):
                self.meth(path, at, m)
            case CCtor(k, _):
                if k.host:
                    self.fail(path, at, f"makes an object of the host class {k.name}")
                if is_thread(k):
                    self.fail(path, at, "makes a Thread (a job starts no threads)")
                self.cls(path, at, k)
                init = ctor_meth(k)
                if init is not None:
                    self.meth(path, at, init)
            case CBuiltin(b):
                self.builtin(path, at, b)

    def builtin(self, path: list[str], at: Place, b: Builtin) -> None:
        if b.op == "job_submit":
            self.fail(path, at, "submits a job (a job inside a job is not supported yet)")
        drawn = b.form == "function" and b.cpp.startswith("snakehead::random::")
        if drawn or b.op == "random_random" or b.op == "random_seed":
            self.fail(path, at, "uses the random module")
        if b.form == "function" and b.cpp in ("snakehead::heap::collect", "snakehead::heap::hold", "snakehead::heap::held", "snakehead::heap::freeze", "snakehead::heap::unfreeze",
                                                  "snakehead::heap::frozen"):
            self.fail(path, at, "uses the gc module")
        if b.cpp.startswith("snakehead::ffi::Destructor{") and b.cpp.endswith("::Runs::c}"):
            self.fail(path, at, "calls ffi.gc, whose destructor is a host function")

    # -- the values it may hold --

    def cls(self, path: list[str], at: Place, c: Cls) -> None:
        """Every dunder method of the class, its bases' and its subclasses' (the runtime may call them without a call in
        the HIR), and the classes of its fields."""
        entered = self.enter(c.module, at, c.name)
        self.cls_inside(path, at, c)
        self.leave(entered)

    def cls_inside(self, path: list[str], at: Place, c: Cls) -> None:
        if c.index in self.classes:
            return
        self.classes[c.index] = True
        if c.host:
            self.fail(path, at, f"uses a value of the host class {c.name}")
        g = generic_of(c)
        if g is not c:
            self.cls(path, at, g)
        for t in c.targs:
            self.ty(path, at, t)
        if c.base is not None:
            self.cls(path, at, c.base)
        if c.erased is not None:
            self.cls(path, at, c.erased)
        for fd in c.fields + c.dfields:
            self.ty(path, at, fd.ty)
        for k in c.class_vars:
            self.ty(path, at, k.ty)
        for m in c.methods:
            if is_dunder(m.name):
                self.meth(path, at, m, True)
        for made in (c.dstr, c.dfmt, c.dinit):
            if made is not None:
                self.meth(path, at, made, True)
        for d in c.subclasses:
            self.cls(path, at, d)

    def enum(self, path: list[str], e: Enum) -> None:
        if e.index in self.enums:
            return
        self.enums[e.index] = True
        for own in (e.own_str, e.own_repr):
            if own is not None:
                self.func(path, own)
        for name, f in e.methods:
            if is_dunder(name):
                self.func(path, f)

    def ty(self, path: list[str], at: Place, t: Ty) -> None:
        match t:
            case TInt() | TFloat() | TBool() | TStr() | TBytes() | TByteArray() | TNone() | TFixed() | TVar() | TAny():
                pass
            case TList(u) | TTupleOf(u) | TOptional(u) | TIter(u) | TCoro(u) | TJob(u) | TSet(u) | TFrozenSet(u) | TType(u):
                self.ty(path, at, u)
            case TPlain(name):
                if name == "executor":
                    self.fail(path, at, "uses an InterpreterPoolExecutor (a job inside a job is not supported yet)")
            case TArray():
                what = "holds an array.array, which a job does not take or give yet (pass its tobytes() or tolist())"
                self.fail(path, at, what)
            case TTuple(ts) | TUnion(ts):
                for u in ts:
                    self.ty(path, at, u)
            case TGen(y, s, r):
                self.ty(path, at, y)
                self.ty(path, at, s)
                self.ty(path, at, r)
            case TDict(k, v) | TDictView(_, k, v):
                self.ty(path, at, k)
                self.ty(path, at, v)
            case TFunc(params, r):
                self.ty(path, at, r)
                for u in params:
                    self.ty(path, at, u)
            case TClass(i):
                self.cls(path, at, self.p.classes[i])
            case TEnum(i):
                self.enum(path, self.p.enums[i])
            case TLiteral(u, _):
                self.ty(path, at, u)

    # -- the code --

    def constant(self, path: list[str], at: Place, k: Const) -> None:
        if k.runtime == "sys_argv":
            self.fail(path, at, "reads sys.argv")
        if k.runtime != "":
            self.fail(path, at, f"reads the host value {k.name}")
        if not immutable(self.p, k.ty):
            what = f"the module constant {k.name}" if k.cls is None else f"the class variable {k.cls.name}.{k.name}"
            self.fail(path, at, f"reads {what}, of the mutable type {ty_name(self.p, k.ty)}")

    def expr(self, path: list[str], x: Expr) -> None:
        at = (x.line, x.col)
        match x.e:
            case Local(v) if v.is_global:
                self.fail(path, at, f"reads the module variable {v.name}")
            case ConstRef(k):
                self.constant(path, at, k)
            case Call(c, _):
                self.callee(path, at, c)
            case FuncRef(f) | GenericRef(f, _):
                if f.host:
                    self.fail(path, at, f"names the host function {f.name} as a value")
                self.func(path, f)
            case Closure(f):
                self.func(path, f)
            case BoundMethod(_, m) | Operator(m, _, _):
                self.meth(path, at, m)
            case _:
                pass
        self.ty(path, at, x.ty)
        for y in children(x):
            self.expr(path, y)

    def stmt(self, path: list[str], s: Stmt) -> None:
        at = (s.line, s.col)
        assigned = assigned_by(s)
        for v in assigned:
            if v.is_global:
                self.fail(path, at, f"assigns the module variable {v.name}")
        match s.s:
            case With(_, _, enter, leave, _):
                self.meth(path, at, enter)
                self.meth(path, at, leave)
            case BaseInit(m, _, _):
                self.meth(path, at, m)
            case _:
                pass
        for x in stmt_exprs(s):
            self.expr(path, x)
        # (the types after the expressions: a host class's object made is reported as made)
        for v in assigned:
            self.ty(path, at, v.ty)
        match s.s:
            case Try(_, hs, _, _):
                for h in hs:
                    for c in h.classes:
                        self.cls(path, (h.line, h.col), c)
            case _:
                pass
        for b in sub_blocks(s):
            self.block(path, b)

    def block(self, path: list[str], ss: list[Stmt]) -> None:
        for s in ss:
            self.stmt(path, s)


# -- the program -------------------------------------------------------------------------------------------------------------


def check_job(p: Program, line: int, root: Func) -> None:
    Job(p, line, root).func([], root)


def is_thread(c: Cls) -> bool:
    """threading.Thread, or a class derived from it."""
    k: Cls | None = c
    while k is not None:
        if k.name == "Thread" and k.module == "threading":
            return True
        k = k.base
    return False


def submissions(p: Program, x: Expr) -> None:
    match x.e:
        case Call(CBuiltin(Builtin("job_submit")), [_, Expr(e=FuncRef(f)), *_]):
            check_job(p, x.line, f)
        case _:
            pass
    for y in children(x):
        submissions(p, y)


def body(p: Program, ss: list[Stmt]) -> None:
    for s in ss:
        for x in stmt_exprs(s):
            submissions(p, x)
        for b in sub_blocks(s):
            body(p, b)


def program(p: Program) -> None:
    for m in p.modules:
        for f in m.funcs:
            body(p, f.body)
        for c in m.classes:
            for me in c.methods:
                body(p, me.body)
        for f in m.closures + m.method_closures:
            body(p, f.body)
