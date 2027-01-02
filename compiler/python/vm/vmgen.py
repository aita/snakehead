# SPDX-License-Identifier: MIT
"""The VM's generator (compiler/ocaml/src/vm/vmgen.ml), but for the host glue and reflect.fields(): reads
a program's HIR and makes the image `snakehead build --vm -X from-hir` writes, byte for byte, or says what it does not
generate yet (docs/design/self-hosting-vm.md).
"""

from __future__ import annotations

from hir.hir import (
    Assign,
    Await,
    Call,
    CBuiltin,
    Cls,
    Comp,
    Expr,
    Func,
    Handler,
    If,
    Leaf,
    Local,
    Meth,
    Param,
    Program,
    Raise,
    Return,
    Stmt,
    TAny,
    TClass,
    TDict,
    TFrozenSet,
    TGen,
    TIter,
    TList,
    TOptional,
    Try,
    TSet,
    TStr,
    TTuple,
    TTupleOf,
    TUnion,
    Ty,
    Var,
    Yield,
    YieldFrom,
    children,
    generic_of,
    is_bridge,
    shown_own,
    stmt_blocks,
    stmt_exprs,
)
from syntax.made import written_name
from vm.image import Unsupported
from vm.vm_class import compile_dc_init, emit_class, ordered_classes
from vm.vm_code import SENT, Code, Frame, Locals, emit_func
from vm.vm_expr import func_link
from vm.vm_layout import link_name, meth_link, note_own, note_std, refuse_hosts
from vm.vm_ops import GEN, LOADNIL, NEWTUP, RET0
from vm.vm_stmt import stmts
from vm.vm_types import (
    BOOL,
    BOUND,
    SHARED,
    ClassInstance,
    ClosureInstance,
    FuncInstance,
    Gen,
    MethInstance,
    class_link,
    combination,
    constrained_args,
    dict_key_ok,
    has_tvar,
    in_instance,
    tuple_type,
)


def has_yield(f: Func) -> bool:
    return f.generator or f.is_async


def cell(g: Gen, v: Var) -> int:
    return tuple_type(g, TTuple((v.ty,)), 0)


def block_yields(body: list[Stmt]) -> bool:
    for s in body:
        match s.s:
            case Yield() | YieldFrom() | Await():
                return True
            case _:
                if any(block_yields(b) for b in stmt_blocks(s)):
                    return True
    return False


def compile_body(
    g: Gen,
    params: list[Param],
    ret: Ty,
    generator: bool,
    body: list[Stmt],
    receiver: Ty | None,
    captures: list[Var],
    captures_self: bool,
) -> Code:
    code = Code()
    match ret:
        case TIter(t) | TGen(t, _, _):
            code.yields = t
        case _:
            pass
    if generator:
        # a generator's call makes the generator, its arguments in its registers
        code.abc(GEN, 0, 0, 0)
    if receiver is not None:
        code.temp(0)
        code.rtypes.append((0, receiver))
    names = Locals()
    names.block(body)
    held: list[Var] = []
    for p in params:
        r = code.temp(0)
        code.vars[p.var.id] = r
        code.var_regs[r] = True
        held.append(p.var)
    arguments = {v.id: True for v in held}
    # a closure's captures, then self if it reads it: copied there by the call
    for v in captures:
        r = code.temp(0)
        code.vars[v.id] = r
        code.var_regs[r] = True
        held.append(v)
    if captures_self:
        code.self_reg = code.temp(0)
    given = {v.id: True for v in held}
    own: list[Var] = []
    for v in names.vars:
        code.reg_of(v, 0)
        own.append(v)
        if v.id not in given:
            held.append(v)
    # the registers given so far are the variables' for the whole call: each holds its variable's values (a
    # cell, a 1-tuple, for one a closure shares and changes), or the 0 the call clears it to. (A
    # parameter a closure changes holds the argument until its cell is made: left untyped.)
    for v in held:
        if v.boxed:
            if v.id not in arguments:
                code.rtypes.append((code.vars[v.id], TTuple((v.ty,))))
        elif not v.is_global:
            code.rtypes.append((code.vars[v.id], v.ty))
    for p in params:
        if p.var.boxed:
            r = code.vars[p.var.id]
            code.abc(NEWTUP, r, r, 1)
            code.word(cell(g, p.var))
    for v in own:
        if v.boxed and v.id not in given:
            r = code.vars[v.id]
            code.abc(LOADNIL, r, 0, 0)
            code.abc(NEWTUP, r, r, 1)
            code.word(cell(g, v))
    stmts(g, code, body)
    code.abc(RET0, 0, 0, 0)
    return code


def init_once(g: Gen, f: Func) -> list[Stmt]:
    """A module's initialisation runs once: the first import runs the top, a later one nothing; marked as
    started before the top runs, unmarked again when it raises."""
    done = Var(-900000, BOOL, True, False, False, "$done", "", f.module)

    def mark(v: int) -> Stmt:
        return Stmt(Assign(done, Expr(Leaf("bool", v), BOOL, f.line)), -1, f.line)

    base = [c for c in g.program.classes if c.builtin and c.name == "BaseException"]
    reset = Handler(base, None, [mark(0), Stmt(Raise(None, None), -1, f.line)])
    return [
        Stmt(If(Expr(Local(done), BOOL, f.line), [Stmt(Return(None), -1, f.line)], []), -1, f.line),
        mark(1),
        Stmt(Try(f.body, [reset], [], []), -1, f.line),
    ]


def shown_name(f: Func) -> str:
    if f.name == "$init" or f.name == "$start":
        return "<module>"
    if f.name == "lambda":
        return "<lambda>"
    if f.traceback_name is not None:
        return f.traceback_name
    # (a built-in as a value, stdlib/_dyn_builtins.py: max, where the module calls it max_)
    return f.name.removesuffix("_") if f.module == "_dyn_builtins" and len(f.name) > 1 else written_name(f.name)


def compile_func(g: Gen, file: str, f: Func) -> None:
    g.here_mod = f.module
    g.in_init = f.name == "$init"
    g.cur_file = file
    if f.host or len(f.tparams) > 0:  # (a generic one: its instances)
        return
    body = init_once(g, f) if g.in_init else f.body
    code = compile_body(g, f.params, f.result, has_yield(f), body, None, f.captures, f.captures_self is not None)
    shown = shown_name(f)
    emit_func(
        g, Frame(func_link(g, f), shown, g.closures.get(f.index, shown), file, f.line, len(f.params), f.params, f.result), code
    )


def compile_func_instance(g: Gen, file: str, link: str, f: Func, of: Func) -> None:
    """Of a generic function f, or of a closure in one: `of` is what is compiled, f what it is called."""
    g.cur_file = file
    g.here_mod = of.module
    g.in_init = False
    code = compile_body(g, of.params, of.result, has_yield(of), of.body, None, of.captures, of.captures_self is not None)
    shown = shown_name(f)
    qual = g.closures.get(f.index, shown)
    emit_func(g, Frame(link, shown, qual, file, f.line, len(of.params), of.params, of.result), code)


def compile_instances(g: Gen) -> None:
    """The instances asked for, each of which may ask for more."""
    at = 0
    while at < len(g.pending):
        one = g.pending[at]
        at += 1
        match one:
            case FuncInstance(link, f, of, targs):
                if len(f.tparams) != len(targs):
                    raise Unsupported("this generic function's type arguments in the VM", f.line)
                if any(has_tvar(g, t) for t in targs):
                    raise Unsupported(TVAR_ARGUMENT, f.line)
                saved = g.enter({n: t for n, t in zip(f.tparams, targs)})
                compile_func_instance(g, g.files[f.module], link, f, of)
                g.leave(saved)
            case MethInstance(link, m, body, owner, targs):
                if any(has_tvar(g, t) for t in targs):
                    raise Unsupported(TVAR_ARGUMENT, m.loc[0])
                bound = {n: t for n, t in zip(m.tparams, targs)}
                d = owner.origin
                if d is not None:
                    for n, t in zip(d.tparams, owner.targs):
                        if n not in bound:
                            bound[n] = t
                saved = g.enter(bound)
                g.cur_file = g.files[m.cls.module]
                meth_body(g, g.cur_file, link, m, body, owner)
                g.leave(saved)
            case ClosureInstance(link, f, bound, file):
                saved = g.enter(bound)
                compile_func_instance(g, file, link, f, f)
                g.leave(saved)
            case ClassInstance(i):
                class_instance(g, i)
    g.pending.clear()


TVAR_ARGUMENT = "a generic function called with a type parameter of a generic class in the VM"


def class_instance(g: Gen, i: Cls) -> None:
    d = generic_of(i)
    file = g.files.get(d.module, "")
    saved = in_instance(g, i)
    for m in d.methods:
        compile_meth(g, file, m, i)
    if d.dataclass and d.dinit is not None:
        compile_dc_init(g, file, i)
    emit_class(g, i)
    g.leave(saved)


def compile_meth(g: Gen, file: str, m: Meth, owner: Cls) -> None:
    """A method; of a generic class, that of its instance `owner`."""
    if m.host or len(m.tparams) > 0:
        return
    body = m
    link = meth_link(m)
    if owner.origin is not None:
        link = f"{class_link(g, owner)}.{link_name(m)}"
        if len(m.instances) > 0:
            # (of a constrained generic class: the combination of its instance's arguments)
            key = constrained_args(owner.origin.constrained, owner.targs)
            body = combination(m.loc[0], m.instances, key)
    meth_body(g, file, link, m, body, owner)


def meth_body(g: Gen, file: str, link: str, m: Meth, of: Meth, owner: Cls) -> None:
    g.cur_file = file
    g.here_mod = m.cls.module
    g.in_init = False
    g.cur_self = owner
    code = compile_body(g, of.params, of.result, block_yields(of.body), of.body, TClass(owner.index), [], False)
    g.cur_self = None
    shown = shown_own(m.name.removeprefix("$set_")) if m.traceback_name is None else m.traceback_name
    name = f"{written_name(generic_of(m.cls).name)}.{shown}"
    # (no file for a method the compiler made, whose frame no traceback shows)
    where = "" if m.name.startswith("$dflt_") or m.name.startswith("$new_") or is_bridge(m) else file
    emit_func(g, Frame(link, shown, name, where, m.loc[0], 1 + len(of.params), of.params, of.result), code)


def note_dicts(t: Ty) -> None:
    """The dicts in a type that a typed one of them would be for dynamic code to read (vm_types.SHARED)."""
    match t:
        case TDict(TStr(), TAny()):
            return
        case TDict(k, v):
            if dict_key_ok(k):
                SHARED[t] = True
            note_dicts(v)
        case TList(e) | TSet(e) | TFrozenSet(e) | TTupleOf(e) | TOptional(e, _):
            note_dicts(e)
        case TTuple(ts):
            for u in ts:
                note_dicts(u)
        case TUnion(ms):
            for u in ms:
                note_dicts(u)
        case _:
            pass


def shared_in(x: Expr) -> None:
    match x.e:
        case Call(CBuiltin(built), [y]) if built.op == "dynamic" and built.name == "reflist":
            note_dicts(y.ty)
        case Comp(body, _):
            shared_of(body)
        case _:
            pass
    for y in children(x):
        shared_in(y)


def shared_of(body: list[Stmt]) -> None:
    """The types of dicts that an Any is made of in these statements."""
    for s in body:
        for x in stmt_exprs(s):
            shared_in(x)
        for b in stmt_blocks(s):
            shared_of(b)


def compile_program(p: Program) -> bytearray:
    note_std(p)
    note_own(p)
    SHARED.clear()
    SENT.clear()
    for m in p.modules:
        if m.main is not None:
            shared_of(m.main.body)
        for f in m.funcs + m.closures + m.method_closures:
            shared_of(f.body)
        for c in m.classes:
            for meth in c.methods:
                shared_of(meth.body)
    if len(SHARED) > 0:
        try:
            g = Gen(p)
            image = generated(g, p)
            if not any(n.startswith("import.") for n in g.image.natives.index):  # (with images of other modules, each dict is as its type alone says)
                return image
        except Unsupported:
            pass
        SHARED.clear()
    return generated(Gen(p), p)


def generated(g: Gen, p: Program) -> bytearray:
    BOUND.clear()
    root = p.modules[p.root]
    for m in p.modules:
        g.files[m.name] = file_of(p, m is root, m.file)
        g.lines[file_of(p, m is root, m.file)] = m.source.split("\n")
    classes: list[Cls] = []
    for m in p.modules:
        for c in m.classes:
            if not c.host:
                refuse_hosts(c)
                if len(c.tparams) == 0:  # (a generic one: its instances)
                    classes.append(c)
    for m in p.modules:
        file = file_of(p, m is root, m.file)
        for c in m.classes:
            if not c.host and len(c.tparams) == 0:
                for meth in c.methods:
                    compile_meth(g, file, meth, c)
                if c.dataclass and c.dinit is not None:
                    compile_dc_init(g, file, c)
    for m in p.modules:
        file = file_of(p, m is root, m.file)
        for f in m.funcs:
            compile_func(g, file, f)
        for f, outer in zip(m.closures, m.closure_outers):
            if len(outer.tparams) == 0:
                compile_func(g, file, f)
        for f in m.method_closures:
            compile_func(g, file, f)
    for c in ordered_classes(classes):
        emit_class(g, c)
    compile_instances(g)
    # the first module's start, or with no initialisation the function its main guard calls
    entry = f"{root.name}.$start"
    if root.main is not None and not any(f.name == "$start" for f in root.funcs):
        entry = f"{root.main.module}.{root.main.name}"
    return g.image.write(entry, [(m.name, m.mode) for m in p.modules])


def file_of(p: Program, is_root: bool, file: str) -> str:
    """The first module by its name alone; a package's __main__.py with the package's, as its other modules."""
    parts = file.split("/")
    if not is_root:
        # (none for a module of stdlib/, whose frames a traceback does not show)
        return "" if "stdlib" in parts[:-1] else file
    return "/".join(parts[-2:]) if parts[-1] == "__main__.py" else parts[-1]
