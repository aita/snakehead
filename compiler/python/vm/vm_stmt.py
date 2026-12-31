# SPDX-License-Identifier: MIT
"""The code of the statements (vmgen.ml, "statements")."""

from __future__ import annotations

from base.not_ported import NotPorted
from hir.hir import (
    Arith,
    Assign,
    AugField,
    AugIndex,
    AugLocal,
    Await,
    BaseInit,
    Builtin,
    Call,
    CBuiltin,
    Cls,
    Expr,
    ExprStmt,
    FieldRec,
    ForIter,
    ForList,
    ForRange,
    Handler,
    If,
    Index,
    Items,
    Leaf,
    Local,
    Meth,
    Raise,
    Return,
    SetField,
    SetIndex,
    Simple,
    Stmt,
    TAny,
    TArray,
    TBool,
    TByteArray,
    TClass,
    TCoro,
    TDict,
    TDictView,
    Test,
    TGen,
    TIter,
    TList,
    TNone,
    TOptional,
    TPlain,
    Try,
    TSet,
    TStr,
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
    exit_returns_truth,
)
from vm.image import Unsupported
from vm.vm_code import BIAS, Close, Code, Final, Handled, HandlerRange, Leave, Loop, Nothing, Region, sent_var
from vm.vm_dyn import adict_view, bytes_native, dyn, is_bytes, key_value, raw_native, set_inplace, view_list
from vm.vm_expr import (
    any_box,
    attr_native,
    box_reg,
    expr,
    full_order,
    get_op,
    into,
    jump_unless,
    key_there,
    lget,
    load_int,
    lset,
    method_call,
    native,
    object_class,
    runtime_call,
    str_expr,
)
from vm.vm_iter import dict_walk_head, dict_walked
from vm.vm_layout import dc_link, family_tracked, field_index, mlink
from vm.vm_ops import (
    ADDI,
    CALL,
    DGET,
    DSET,
    FORGT,
    FORLT,
    JFGTI,
    JFLTI,
    JMP,
    JT,
    LLEN,
    LOADI,
    LOADK,
    LOADNIL,
    LOOP,
    MOV,
    RAISE,
    RERAISE,
    RESUME,
    RET,
    RET0,
    SETF,
    SETFS,
    SETG,
    SGET,
    STRLEN,
    SUBI,
    TGET,
    YIELD,
)
from vm.vm_types import (
    ANY,
    BOOL,
    INT,
    NONE,
    Gen,
    base_ty,
    classref,
    elt_of,
    generic_class,
    global_index,
    in_instance,
    inst,
    is_adict,
    is_typed_dict,
    resolve,
    ty_name,
    union_ok,
)


def stmts(g: Gen, code: Code, ss: list[Stmt]) -> None:
    for s in ss:
        stmt(g, code, s)


def assign(g: Gen, code: Code, line: int, v: Var, x: Expr) -> None:
    if v.is_global:
        r = expr(g, code, x)
        code.abx(SETG, r, global_index(g, v, line))
    elif v.boxed:
        r = expr(g, code, x)
        code.abc(SETF, code.reg_of(v, line), 0, r)
    else:
        into(g, code, x, code.reg_of(v, line))


def step_var(g: Gen, code: Code, line: int, v: Var, r: int) -> None:
    """A loop's variable given the value in register r."""
    if v.is_global:
        code.abx(SETG, r, global_index(g, v, line))
    else:
        code.abc(MOV, code.reg_of(v, line), r, 0)


def item_type(t: Ty) -> Ty | None:
    match base_ty(t):
        case TList(e) | TDict(_, e):
            return e
        case _:
            return None


def is_list(t: Ty | None) -> bool:
    if t is None:
        return False
    match base_ty(t):
        case TList():
            return True
        case _:
            return False


def is_mutable_set(t: Ty) -> bool:
    match t:
        case TSet():
            return True
        case _:
            return False


def is_bytearray(t: Ty) -> bool:
    match base_ty(t):
        case TByteArray():
            return True
        case _:
            return False


def is_array(t: Ty) -> bool:
    match base_ty(t):
        case TArray():
            return True
        case _:
            return False


def raw_item(t: Ty) -> Ty:
    """The type of an item of an array or a bytearray."""
    match base_ty(t):
        case TArray(item):
            return item
        case _:
            return INT


def in_place(g: Gen, code: Code, line: int, op: str, cur: Expr, x: Expr) -> None:
    """xs += ys and xs *= n of a list, d |= e of a dict: the object itself changed (an alias sees it)."""
    name = "dict.update" if op == "bitor" else "list.extend" if op == "add" else "list.irepeat"
    base = code.temps(2, line)
    into(g, code, cur, base)
    into(g, code, x, base + 1)
    native(g, code, base, 2, name)


def changed_in_place(t: Ty, op: str) -> bool:
    """Whether x op= v changes the set, list or dict x is, by the natives of set_inplace and in_place."""
    if is_mutable_set(t):
        return True
    return (is_list(t) and op in ("add", "mult")) or (is_typed_dict(t) and op == "bitor")


def aug_value(g: Gen, code: Code, line: int, op: str, cur: Expr, x: Expr, t: int, r: int) -> None:
    """The value that `place op= x` stores back, into r: cur (in register t) is what was read of it. A
    set's, a list's, a dict's and a bytearray's own in-place operator changes the object read, which is
    stored back, as CPython's, even where x changes the place."""
    if is_adict(cur.ty) and op == "bitor":
        into(g, code, dyn("ior", cur.ty, line, [cur, x]), r)
    elif is_mutable_set(cur.ty):
        set_inplace(g, code, line, op, cur, x)
        code.abc(MOV, r, t, 0)
    elif changed_in_place(cur.ty, op):
        in_place(g, code, line, op, cur, x)
        code.abc(MOV, r, t, 0)
    elif (is_bytearray(cur.ty) or is_array(cur.ty)) and op in ("add", "mult"):
        bytes_native(g, code, line, raw_native(cur.ty, "iadd" if op == "add" else "imul"), [cur, x], [0, 1], r)
    else:
        into(g, code, Expr(Arith(op, cur, x), cur.ty, line), r)


def stmt(g: Gen, code: Code, s: Stmt) -> None:
    line = s.line
    code.at_line(line)
    saved = code.top
    match s.s:
        case Assign(v, x):
            assign(g, code, line, v, x)
        case AugLocal(v, op, x):
            cur = Expr(Local(v), v.ty, line, s.col)
            if (v.is_global or v.boxed) and changed_in_place(v.ty, op):
                # read once, and the same object stored back, as CPython: code of the program (an __eq__)
                # may give the variable another meanwhile
                t = code.temp(line)
                into(g, code, cur, t)
                read = code.reg_local(t, v.ty, line)
                if is_mutable_set(v.ty):
                    set_inplace(g, code, line, op, read, x)
                else:
                    in_place(g, code, line, op, read, x)
                assign(g, code, line, v, read)
            elif is_mutable_set(v.ty):
                set_inplace(g, code, line, op, cur, x)
            elif is_bytearray(v.ty) and op in ("add", "mult"):
                # b += x, b *= n: the bytearray itself changed (an alias sees it)
                how = Builtin("runtime", "", None, "method", "iadd" if op == "add" else "imul", True, True)
                assign(g, code, line, v, Expr(Call(CBuiltin(how), [cur, x], [0, 1]), TByteArray(), line))
            elif is_array(v.ty) and op in ("add", "mult"):
                r = code.temp(line)
                aug_value(g, code, line, op, cur, x, r, r)
                assign(g, code, line, v, code.reg_local(r, v.ty, line))
            elif changed_in_place(v.ty, op):
                in_place(g, code, line, op, cur, x)
            elif is_adict(v.ty) and op == "bitor":
                assign(g, code, line, v, dyn("ior", v.ty, line, [cur, x]))
            else:
                assign(g, code, line, v, Expr(Arith(op, cur, x), v.ty, line))
        case AugIndex(c, i, op, x):
            aug_index(g, code, line, c, i, op, x)
        case SetIndex(c, i, x):
            set_index(g, code, line, c, i, x)
        case Unpack(vs, x):
            unpack(g, code, line, vs, x)
        case ExprStmt(x):
            r = code.temp(line)
            into(g, code, x, r)
        case If(c, then, orelse):
            jf = jump_unless(g, code, c)
            code.top = saved
            stmts(g, code, then)
            if len(orelse) == 0:
                code.patch(jf, code.here())
            else:
                j = code.jump(JMP, 0)
                code.patch(jf, code.here())
                stmts(g, code, orelse)
                code.patch(j, code.here())
        case While(c, body):
            top = code.here()
            jf = jump_unless(g, code, c)
            code.top = saved
            loop = open_loop(code)
            stmts(g, code, body)
            code.loops.pop()
            for at in loop.conts:
                code.patch(at, top)
            code.jump_to(LOOP, 0, top)
            code.patch(jf, code.here())
            code.patch_here(loop.breaks)
        case ForRange(v, start, stop, step, body):
            match start.e:
                case Call(CBuiltin(Builtin("range_last")), [a, z, k], _):
                    reversed_range(g, code, line, v, a, z, k, body)
                case _:
                    for_range(g, code, line, v, start, stop, step, body)
        case ForList(v, x, body):
            for_list(g, code, line, v, x, body)
        case ForIter(v, x, body):
            for_iter(g, code, line, v, x, body)
        case Return(value):
            if value is None:
                run_cleanups(g, code, len(code.regions))
                code.abc(RET0, 0, 0, 0)
            else:
                # the finally bodies around run first; the value is kept in its register
                r = expr(g, code, value)
                kept = code.temp(line)
                code.abc(MOV, kept, r, 0)
                run_cleanups(g, code, len(code.regions))
                code.abc(RET, kept, 0, 0)
        case Simple("break"):
            loop = code.loops[-1]
            run_cleanups(g, code, len(code.regions) - loop.finally_depth)
            loop.breaks.append(code.jump(JMP, 0))
        case Simple("continue"):
            loop = code.loops[-1]
            run_cleanups(g, code, len(code.regions) - loop.finally_depth)
            loop.conts.append(code.jump(JMP, 0))
        case Simple():
            pass
        case Raise(e, caught):
            if e is not None:
                r = expr(g, code, e)
                code.abc(RAISE, r, 0, 0)
            elif caught is not None:
                code.abc(RERAISE, code.reg_of(caught, line), 0, 0)
            else:
                # the exception being handled, raised on; RuntimeError where none is
                w = code.temp(line)
                native(g, code, w, 0, "exc.reraise")
                code.abc(RERAISE, w, 0, 0)
        case Try(body, hs, orelse, final):
            try_(g, code, line, body, hs, orelse, final)
        case SetField(raw, x, owner, f):
            held, o = object_class(g, owner, raw)
            if held is None:
                attr_native(g, code, line, "attr.set", [o, str_expr(f.name, line), x], [2, 0, 1], code.temp(line))
            else:
                rv = expr(g, code, x)
                ro = expr(g, code, o)
                code.abc(SETFS if family_tracked(g, held) else SETF, ro, field_index(line, held, f.name), rv)
        case AugField(o, f, op, x, owner):
            aug_field(g, code, line, o, f, op, x, owner)
        case BaseInit(m, args, order):
            base = code.temps(1 + len(args), line)
            code.abc(MOV, base, 0, 0)
            for at in full_order(len(args), order):
                into(g, code, args[at], base + 1 + at)
            code.abc(CALL, base, 1 + len(args), 0)
            mine = m.cls if g.cur_self is None else g.cur_self
            code.word(g.image.funcrefs.intern(dc_link(g, mine, m.cls) if m.cls.dinit is m else mlink(g, mine, m)))
        case With(manager, target, enter, leave, body):
            with_(g, code, line, manager, target, enter, leave, body)
        case Yield(x, target):
            yield_(g, code, line, x, target)
        case YieldFrom(x, target):
            yield_from(g, code, line, x, target, sent_var(s))
        case Await(x, target):
            match x.ty:
                case TCoro():
                    # a coroutine awaited: run inside this one, as yield from
                    yield_from(g, code, line, x, target)
                case _:
                    raise NotPorted("hosts")
    code.top = saved


def aug_field(g: Gen, code: Code, line: int, raw: Expr, f: FieldRec, op: str, x: Expr, owner: Cls) -> None:
    k, o = object_class(g, owner, raw)
    ro = expr(g, code, o)
    t = code.temp(line)
    name = str_expr(f.name, line)
    held = code.reg_local(ro, o.ty, line)
    i = 0
    if k is None:
        attr_native(g, code, line, "attr.get", [held, name], [0, 1], t)
    else:
        i = field_index(line, k, f.name)
        code.abc(get_op(g, o, f.name), t, ro, i)
    cur = code.reg_local(t, f.ty, line)
    r = code.temp(line)
    aug_value(g, code, line, op, cur, x, t, r)
    if k is None:
        to = code.temp(line)
        attr_native(g, code, line, "attr.set", [held, name, code.reg_local(r, f.ty, line)], [0, 1, 2], to)
    else:
        code.abc(SETFS if family_tracked(g, k) else SETF, ro, i, r)


def set_index(g: Gen, code: Code, line: int, c: Expr, i: Expr, x: Expr) -> None:
    if is_bytearray(c.ty) or is_array(c.ty):
        to = code.temp(line)
        bytes_native(g, code, line, raw_native(c.ty, "set"), [c, i, x], [2, 0, 1], to)
    else:
        rv = expr(g, code, x)
        if is_adict(c.ty):
            value = code.reg_local(rv, x.ty, line)
            to = code.temp(line)
            into(g, code, dyn("setitem", NONE, line, [c, any_box(i), any_box(value)]), to)
        else:
            rc = expr(g, code, c)
            ri = expr(g, code, i)
            store_item(line, code, c.ty, rc, ri, rv)


def store_item(line: int, code: Code, t: Ty, rc: int, ri: int, rv: int) -> None:
    match base_ty(t):
        case TList(e):
            lset(code, e, rc, ri, rv)
        case TDict():
            code.abc(DSET, rc, ri, rv)
        case _:
            raise Unsupported("storing into this in the VM", line)


def aug_index(g: Gen, code: Code, line: int, c: Expr, i: Expr, op: str, x: Expr) -> None:
    elt = item_type(c.ty)
    if is_adict(c.ty):
        # d[k] op= x: d and k once, the item read, changed and stored
        rd = expr(g, code, c)
        rk = expr(g, code, i)
        held = code.reg_local(rd, c.ty, line)
        key = code.reg_local(rk, i.ty, line)
        ty = key_value(c.ty)[1]
        read = code.temp(line)
        into(g, code, Expr(Index(held, key), ty, line), read)
        to = code.temp(line)
        aug_value(g, code, line, op, code.reg_local(read, ty, line), x, read, to)
        value = code.reg_local(to, ty, line)
        into(g, code, dyn("setitem", NONE, line, [held, any_box(key), any_box(value)]), code.temp(line))
        return
    if is_bytearray(c.ty) or is_array(c.ty):
        raw = raw_item(c.ty)
        rd = expr(g, code, c)
        rk = expr(g, code, i)
        held = code.reg_local(rd, c.ty, line)
        key = code.reg_local(rk, i.ty, line)
        to = code.temp(line)
        into(g, code, Expr(Arith(op, Expr(Index(held, key), raw, line), x), raw, line), to)
        value = code.reg_local(to, raw, line)
        bytes_native(g, code, line, raw_native(c.ty, "set"), [held, key, value], [2, 0, 1], code.temp(line))
        return
    if elt is None:
        raise Unsupported("this[...] op= in the VM", line)
    rc = expr(g, code, c)
    ri = expr(g, code, i)
    key_there(g, code, line, c.ty, rc, ri)
    t = code.temp(line)
    if is_list(c.ty):
        lget(code, elt, t, rc, ri)
    else:
        code.abc(DGET, t, rc, ri)
    cur = code.named_reg(-1000 - t, t, elt, line)
    r = code.temp(line)
    aug_value(g, code, line, op, cur, x, t, r)
    store_item(line, code, c.ty, rc, ri, r)


def unpack(g: Gen, code: Code, line: int, vs: list[Var], x: Expr) -> None:
    match x.e:
        case Items(xs, False, _) if len(xs) == len(vs):
            # a, b = b, a + b: the values in registers, and no tuple made
            base = code.temps(len(xs), line)
            for i, y in enumerate(xs):
                into(g, code, y, base + i)
            for i, v in enumerate(vs):
                step_var(g, code, line, v, base + i)
            return
        case _:
            pass
    r = expr(g, code, x)
    whole = code.temp(line)
    code.abc(MOV, whole, r, 0)
    for i, v in enumerate(vs):
        t = code.temp(line)
        match base_ty(x.ty):
            case TTuple():
                code.abc(TGET, t, whole, i)
            case TList(e) | TTupleOf(e):
                k = code.temp(line)
                code.abx(LOADI, k, i + BIAS)
                lget(code, e, t, whole, k)
            case _:
                raise Unsupported("unpacking this in the VM", line)
        step_var(g, code, line, v, t)


# -- loops ------------------------------------------------------------------------------------------------


def open_loop(code: Code) -> Loop:
    loop = Loop(len(code.regions))
    code.loops.append(loop)
    return loop


def for_range(g: Gen, code: Code, line: int, v: Var, start: Expr, stop: Expr, step: int, body: list[Stmt]) -> None:
    i = code.temp(line)
    into(g, code, start, i)
    n = code.temp(line)
    into(g, code, stop, n)
    k = code.temp(line)
    load_int(g, code, step, k)
    # tested once before the loop; then FORLT steps the counter and jumps back while it is below the stop
    up = step > 0
    jf = code.jump_words(JFLTI if up else JFGTI, i, n, 0)
    top = code.here()
    step_var(g, code, line, v, i)
    loop = open_loop(code)
    stmts(g, code, body)
    code.patch_here(loop.conts)
    back = code.jump_words(FORLT if up else FORGT, i, n, k)
    code.patch(back, top)
    code.loops.pop()
    code.patch(jf, code.here())
    code.patch_here(loop.breaks)


def reversed_range(g: Gen, code: Code, line: int, v: Var, a: Expr, z: Expr, k: Expr, body: list[Stmt]) -> None:
    """reversed(range(a, z, k)): counted down by its number of values, the variable stepped only while one is
    left, so that it never passes the range's last value."""
    w = code.temps(3, line)
    into(g, code, a, w)
    into(g, code, z, w + 1)
    into(g, code, k, w + 2)
    c = code.temp(line)
    cw = code.temps(3, line)
    for j in range(3):
        code.abc(MOV, cw + j, w + j, 0)
    native(g, code, cw, 3, "range_count")
    code.abc(MOV, c, cw, 0)
    i = code.temp(line)
    for j in range(3):
        code.abc(MOV, cw + j, w + j, 0)
    native(g, code, cw, 3, "range_last")
    code.abc(MOV, i, cw, 0)
    zero = code.temp(line)
    one = code.temp(line)
    code.abx(LOADI, zero, BIAS)
    code.abx(LOADI, one, 1 + BIAS)
    jf = code.jump_words(JFGTI, c, zero, 0)
    top = code.here()
    step_var(g, code, line, v, i)
    loop = open_loop(code)
    stmts(g, code, body)
    code.patch_here(loop.conts)
    code.abc(SUBI, c, c, one)
    done = code.jump_words(JFGTI, c, zero, 0)
    code.abc(SUBI, i, i, w + 2)
    code.jump_to(LOOP, 0, top)
    code.loops.pop()
    code.patch(jf, code.here())
    code.patch(done, code.here())
    code.patch_here(loop.breaks)


def for_dict(g: Gen, code: Code, line: int, v: Var, d: Expr, mode: int, body: list[Stmt]) -> None:
    """Over a dict or a view of one, by position in its entries as CPython's dictiter (dict.walk): a key
    deleted and another added go on; its size checked at each step."""
    w = code.temps(7, line)
    into(g, code, d, w + 4)
    # (for k, v in d.items(): the pair has a name of the compiler's own, which nothing else reads)
    pair: list[Var] = []
    if mode == 2 and v.name.startswith("$item") and len(body) > 0:
        match body[0].s:
            case Unpack([a, b], Expr(Local(x))) if x.id == v.id:
                pair = [a, b]
                body = body[1:]
            case _:
                pass
    top, jf, item = dict_walk_head(g, code, line, w, mode, d.ty, apart=len(pair) > 0)
    if len(pair) > 0:
        step_var(g, code, line, pair[0], item)
        step_var(g, code, line, pair[1], item + 1)
    else:
        step_var(g, code, line, v, item)
    loop = open_loop(code)
    stmts(g, code, body)
    code.patch_here(loop.conts)
    code.jump_to(LOOP, 0, top)
    code.loops.pop()
    code.patch(jf, code.here())
    code.patch_here(loop.breaks)


def for_bytearray(g: Gen, code: Code, line: int, v: Var, x: Expr, body: list[Stmt]) -> None:
    """By position, the length read again at each step: the body may change the bytearray or the array."""
    seq = code.temp(line)
    into(g, code, x, seq)
    i = code.temp(line)
    code.abx(LOADI, i, BIAS)
    one = code.temp(line)
    code.abx(LOADI, one, 1 + BIAS)
    w = code.temps(2, line)
    top = code.here()
    code.abc(MOV, w, seq, 0)
    native(g, code, w, 1, raw_native(x.ty, "len"))
    jf = code.jump_words(JFLTI, i, w, 0)
    code.abc(MOV, w, seq, 0)
    code.abc(MOV, w + 1, i, 0)
    native(g, code, w, 2, raw_native(x.ty, "get"))
    step_var(g, code, line, v, w)
    loop = open_loop(code)
    stmts(g, code, body)
    code.patch_here(loop.conts)
    code.abc(ADDI, i, i, one)
    code.jump_to(LOOP, 0, top)
    code.loops.pop()
    code.patch(jf, code.here())
    code.patch_here(loop.breaks)


def for_get(code: Code, elt: Ty | None, d: int, seq: int, i: int) -> None:
    if elt is None:
        code.abc(SGET, d, seq, i)
    else:
        lget(code, elt, d, seq, i)


def for_list(g: Gen, code: Code, line: int, v: Var, x: Expr, body: list[Stmt]) -> None:
    walked = dict_walked(x)
    if walked is not None:
        for_dict(g, code, line, v, walked[0], walked[1], body)
        return
    if is_bytearray(x.ty) or is_array(x.ty):
        for_bytearray(g, code, line, v, x, body)
        return
    if is_bytes(x.ty):
        # each byte as an int: over list(b)
        how = Builtin("runtime", "", None, "method", "to_list", True, False)
        for_list(g, code, line, v, Expr(Call(CBuiltin(how), [x], [0]), TList(INT), x.line), body)
        return
    elt: Ty | None = None   # (none: a str)
    of = x
    if is_adict(x.ty):
        of = adict_view(line, "keys", x)
    match base_ty(of.ty):
        case TDictView():
            elt = elt_of(line, of.ty)
            of = view_list(of)
        case TList(e) | TTupleOf(e):
            elt = e
        case TStr():
            pass
        case _:
            raise Unsupported("a for loop over this in the VM", line)
    seq = code.temp(line)
    into(g, code, of, seq)
    i = code.temp(line)
    code.abx(LOADI, i, BIAS)
    one = code.temp(line)
    code.abx(LOADI, one, 1 + BIAS)
    n = code.temp(line)
    t = code.temp(line)
    top = code.here()
    code.abc(STRLEN if elt is None else LLEN, n, seq, 0)
    jf = code.jump_words(JFLTI, i, n, 0)
    if v.is_global:
        for_get(code, elt, t, seq, i)
        code.abx(SETG, t, global_index(g, v, line))
    else:
        for_get(code, elt, code.reg_of(v, line), seq, i)
    loop = open_loop(code)
    stmts(g, code, body)
    code.patch_here(loop.conts)
    code.abc(ADDI, i, i, one)
    code.jump_to(LOOP, 0, top)
    code.loops.pop()
    code.patch(jf, code.here())
    code.patch_here(loop.breaks)


def is_item(x: Expr, v: Var) -> bool:
    """Whether x is v, or a call of one argument (an unpacking's test) of it."""
    match x.e:
        case Local(read):
            return read.id == v.id
        case Call(_, [y], _):
            return is_item(y, v)
        case _:
            return False


def for_iter(g: Gen, code: Code, line: int, v: Var, iterable: Expr, body: list[Stmt]) -> None:
    """Over a generator: one made for the loop (closed when the loop is left early, as CPython closes the one the
    loop held), or one that may be held elsewhere (left open)."""
    x = iterable
    owned = g.let_go.made(iterable)
    match iterable.e:
        case Call(CBuiltin(Builtin("iterator_op", "borrow")), [held], _):
            x = held
        case _:
            pass
    gen = code.temp(line)
    into(g, code, x, gen)
    sent = code.temp(line)
    code.abc(LOADNIL, sent, 0, 0)
    t = code.temps(2, line)
    region = Region(Close(gen))
    if owned:
        code.regions.append(region)
    top = code.here()
    code.abc(RESUME, t, gen, sent)
    # (for a, b in x: the item has a name of the compiler's own, which only the unpacking after it reads)
    apart = False
    if v.name.startswith("$item") and len(body) > 0:
        match body[0].s:
            case Unpack(_, value):
                apart = is_item(value, v)
            case _:
                pass
    code.word(1 | (0x200 if apart else 0))
    jt = code.jump(JT, t + 1)
    step_var(g, code, line, v, t)
    loop = open_loop(code)
    stmts(g, code, body)
    code.patch_here(loop.conts)
    code.jump_to(LOOP, 0, top)
    code.loops.pop()
    code.patch(jt, code.here())
    end = code.here()
    if owned:
        code.regions.pop()
    code.patch_here(loop.breaks)
    if owned:
        # a break lands here too: let go of it (nothing to do when it ended)
        code.abc(RESUME, t, gen, sent)
        code.word(5)
        # an exception leaving the loop lets go of it too, then goes on
        over = code.jump(JMP, 0)
        e = code.temp(line)
        code.add_handler(top, end, region.holes, -1, code.here(), e)
        code.abc(RESUME, t, gen, sent)
        code.word(5)
        code.abc(RERAISE, e, 0, 0)
        code.patch(over, code.here())


# -- exceptions ----------------------------------------------------------------------------------------------


def run_cleanups(g: Gen, code: Code, n: int) -> None:
    """The innermost n cleanups, innermost first (a return, break or continue leaving them)."""
    saved = code.regions
    starts: list[int] = []
    for k in range(n):
        at = len(saved) - 1 - k
        code.regions = saved[:at]
        starts.append(code.here())
        match saved[at].cleanup:
            case Final(body):
                stmts(g, code, body)
            case Close(reg):
                t = code.temps(2, 0)
                code.abc(RESUME, t, reg, reg)
                code.word(5)
            case Handled(reg):
                handling_leave(g, code, 0, reg)
            case Leave(reg, ty, leave, line):
                with_exit(g, code, line, reg, ty, leave, -1)
            case Nothing():
                pass
    code.regions = saved
    # (what a cleanup raises, or one after it, is outside the statement it is of)
    for k, start in enumerate(starts):
        saved[len(saved) - 1 - k].holes.append((start, code.here()))


def handling_leave(g: Gen, code: Code, line: int, previous: int) -> None:
    w = code.temp(line)
    code.abc(MOV, w, previous, 0)
    native(g, code, w, 1, "exc.leave")


def handling(g: Gen, code: Code, line: int, e: int, body: list[Stmt]) -> None:
    """The exception in register e is the one being handled while body runs."""
    previous, region = handling_enter(g, code, line, e)
    start = code.here()
    stmts(g, code, body)
    handling_end(g, code, line, previous, region, start)


def handling_enter(g: Gen, code: Code, line: int, e: int) -> tuple[int, Region]:
    previous = code.temp(line)
    w = code.temp(line)
    code.abc(MOV, w, e, 0)
    native(g, code, w, 1, "exc.enter")
    code.abc(MOV, previous, w, 0)
    return (previous, code.enter_region(Handled(previous)))


def handling_end(g: Gen, code: Code, line: int, previous: int, region: Region, start: int) -> None:
    """What was handled before is again, however the code from `start` is left: at its end, by a jump (a
    cleanup), or by an exception."""
    stop = code.here()
    code.regions.pop()
    handling_leave(g, code, line, previous)
    if stop > start:
        over = code.jump(JMP, 0)
        again = code.temp(line)
        code.add_handler(start, stop, region.holes, -1, code.here(), again)
        handling_leave(g, code, line, previous)
        code.abc(RERAISE, again, 0, 0)
        code.patch(over, code.here())


def try_(g: Gen, code: Code, line: int, body: list[Stmt], hs: list[Handler], orelse: list[Stmt], final: list[Stmt]) -> None:
    start = code.here()
    outer = Region(Final(final))
    if len(final) > 0:
        code.regions.append(outer)
    inner = code.enter_region(Nothing())
    stmts(g, code, body)
    code.regions.pop()
    end = code.here()
    to_else = code.jump(JMP, 0)
    ends: list[int] = []
    for h in hs:
        target = code.here()
        reg = code.temp(line) if h.var is None else code.reg_of(h.var, line)
        for c in h.classes:
            cls = -1 if c.builtin and c.name == "BaseException" else classref(g, c)
            code.add_handler(start, end, inner.holes, cls, target, reg)
        handling(g, code, line, reg, h.body)
        ends.append(code.jump(JMP, 0))
    code.patch(to_else, code.here())
    stmts(g, code, orelse)
    code.patch_here(ends)
    if len(final) > 0:
        code.regions.pop()
        region_end = code.here()
        # normal completion: the finally, then on
        stmts(g, code, final)
        over = code.jump(JMP, 0)
        # any exception in the body, the handlers or else: the finally, then raised again
        e = code.temp(line)
        code.add_handler(start, region_end, outer.holes, -1, code.here(), e)
        handling(g, code, line, e, final)
        code.abc(RERAISE, e, 0, 0)
        code.patch(over, code.here())


# -- with ----------------------------------------------------------------------------------------------------


def exit_args(g: Gen, code: Code, line: int, manager: int, ty: Ty, leave: Meth, e: int) -> list[Expr]:
    """__exit__'s arguments on the manager in a register: the class, the value and the traceback of the exception
    in register e, or None for all three (-1)."""
    out = [code.reg_local(manager, ty, line)]
    for i, p in enumerate(leave.params):
        t = p.var.ty
        if e < 0:
            out.append(Expr(Leaf("none"), t, line))
        elif i == 0:
            of = Expr(Test("type_of", code.reg_local(e, exception_type(g), line)), t, line)
            match base_ty(t):
                case TAny():
                    out.append(any_box(Expr(of.e, TPlain("exception_type"), line)))
                case _:
                    out.append(of)
        elif i == 2:
            out.append(runtime_call("snakehead::exception_traceback_read", t, line, [code.reg_local(e, t, line)]))
        else:
            out.append(code.reg_local(e, t, line))
    return out


def exception_type(g: Gen) -> Ty:
    for c in g.program.classes:
        if c.builtin and c.name == "BaseException":
            return TClass(c.index)
    raise Unsupported("a with in a program without BaseException", 0)


def with_exit(g: Gen, code: Code, line: int, manager: int, ty: Ty, leave: Meth, e: int) -> None:
    saved = code.top
    args = exit_args(g, code, line, manager, ty, leave, e)
    d = code.temp(line)
    code.at_line(line)  # (as CPython reports an __exit__'s error)
    method_call(g, code, line, leave, leave.is_virtual, args, list(range(len(args))), d)
    code.top = saved


def entered_type(g: Gen, manager: Ty, enter: Meth) -> Ty:
    """What __enter__ gives, a Self as the manager's class."""
    match enter.result:
        case TClass(i) if g.program.classes[i].is_self:
            return manager
        case _:
            pass
    match manager:
        case TClass(k) if generic_class(g.program.classes[k]):
            # (of a generic class's instance: __enter__'s type in its arguments)
            saved = in_instance(g, inst(g, g.program.classes[k]))
            try:
                return resolve(g, enter.result)
            finally:
                g.leave(saved)
        case _:
            return enter.result


def with_(g: Gen, code: Code, line: int, x: Expr, target: Var | None, enter: Meth, leave: Meth, body: list[Stmt]) -> None:
    """The manager's __enter__, then the body; __exit__ with the exception that leaves the body, which a true
    result swallows, or with three Nones when it ends, returns, breaks or continues."""
    manager = code.temp(line)
    into(g, code, x, manager)
    entered = code.temp(line)
    ety = entered_type(g, x.ty, enter)
    method_call(g, code, line, enter, enter.is_virtual, [code.reg_local(manager, x.ty, line)], [0], entered)
    if target is not None:
        assign(g, code, line, target, code.reg_local(entered, ety, line))
    region = code.enter_region(Leave(manager, x.ty, leave, line))
    start = code.here()
    stmts(g, code, body)
    stop = code.here()
    code.regions.pop()
    with_exit(g, code, line, manager, x.ty, leave, -1)
    over = code.jump(JMP, 0)
    # an exception leaving the body (not one an __exit__ copied for a jump raises)
    e = code.temp(line)
    code.add_handler(start, stop, region.holes, -1, code.here(), e)
    saved = code.top
    args = exit_args(g, code, line, manager, x.ty, leave, e)
    r = code.temp(line)
    code.at_line(line)
    # whatever it returned, by its truth, asked while the exception is still handled
    returned = base_ty(leave.result)
    t = r
    match returned:
        case TBool() | TNone():
            pass
        case _:
            t = code.temp(line)
    previous, handled = handling_enter(g, code, line, e)
    first = code.here()
    method_call(g, code, line, leave, leave.is_virtual, args, list(range(len(args))), r)
    if t != r:
        value = code.reg_local(r, returned, line)
        truth = dyn("truth", BOOL, line, [value]) if returned == ANY else Expr(Test("truth", value), BOOL, line)
        into(g, code, truth, t)
    handling_end(g, code, line, previous, handled, first)
    if exit_returns_truth(leave):
        # a true result swallows it: on after the with
        j = code.jump(JT, t)
        code.abc(RERAISE, e, 0, 0)
        code.patch(j, code.here())
    else:
        code.abc(RERAISE, e, 0, 0)
    code.top = saved
    code.patch(over, code.here())


# -- generators ------------------------------------------------------------------------------------------------


def store_reg(g: Gen, code: Code, line: int, v: Var, r: int) -> None:
    if v.is_global:
        code.abx(SETG, r, global_index(g, v, line))
    elif v.boxed:
        code.abc(SETF, code.reg_of(v, line), 0, r)
    else:
        code.move(code.reg_of(v, line), r)


def holds_none(t: Ty) -> bool:
    match base_ty(t):
        case TNone() | TOptional() | TAny():
            return True
        case TUnion(ts):
            return any(u == TNone() for u in ts)
        case _:
            return False


def yield_(g: Gen, code: Code, line: int, x: Expr, target: Var | None) -> None:
    r = expr(g, code, x)
    if target is None:
        code.abc(YIELD, r, 0, 0)
        return
    # (a global's or a captured variable's: the value sent into a temporary, then stored)
    direct = not target.is_global and not target.boxed
    to = code.reg_of(target, line) if direct else code.temp(line)
    code.abc(YIELD, r, to, 2 if target.ty == ANY else 1)
    if not holds_none(target.ty):
        # a send type that cannot hold None: next() or a for loop resuming it is a TypeError
        w = code.temp(line)
        code.abx(LOADK, w, g.image.str_const(ty_name(g, resolve(g, target.ty)).encode("utf-8")))
        native(g, code, w, 1, "gen.check_sent")
    if not direct:
        store_reg(g, code, line, target, to)


def yields_of(t: Ty) -> Ty:
    match base_ty(t):
        case TIter(y) | TGen(y, _, _):
            return y
        case _:
            return ANY


def sends_any(t: Ty) -> bool:
    match base_ty(t):
        case TGen(_, sent, _):
            return sent == ANY
        case _:
            return False


def yield_from(g: Gen, code: Code, line: int, x: Expr, target: Var | None, taken: Var | None = None) -> None:
    """Each value the generator yields is yielded on, what is sent passed on; its return value is the target's."""
    gen = code.temp(line)
    into(g, code, x, gen)
    sent = code.temp(line) if taken is None else code.reg_of(taken, line)
    code.abc(LOADNIL, sent, 0, 0)
    t = code.temps(2, line)
    top = code.here()
    code.abc(RESUME, t, gen, sent)
    # (2: what is sent is an Any, passed on as it is; the inner one converts it where its own is not: RESUME's bit 8)
    sends = 2 if sends_any(x.ty) else 1
    code.word(1 | 0x80 | (0x100 if sends == 2 else 0))  # what was sent to this generator, None or not, sent on
    check = code.here()
    jt = code.jump(JT, t + 1)
    start = code.here()
    inner = yields_of(x.ty)
    if union_ok(g, code.yields) and not union_ok(g, inner):
        # into the union this generator yields, each value of a generator of one of its members
        boxed = code.temp(line)
        box_reg(g, code, line, inner, t, boxed)
        code.abc(YIELD, boxed, sent, sends)
    else:
        code.abc(YIELD, t, sent, sends)
    end = code.here()
    code.jump_to(LOOP, 0, top)
    # closed while it waits here: the generator it delegates to is closed first, then GeneratorExit goes
    # on, as CPython's yield from does
    e = code.temp(line)
    code.handlers.append(HandlerRange(start, end, code.here(), g.image.classrefs.intern("GeneratorExit"), e))
    c = code.temps(2, line)
    code.abc(RESUME, c, gen, gen)
    code.word(4)
    code.abc(RERAISE, e, 0, 0)
    # another exception thrown in while it waits here: thrown into the generator it delegates to, and on
    # as its next value, or its end, says
    thrown = code.temp(line)
    code.handlers.append(HandlerRange(start, end, code.here(), -1, thrown))
    code.abc(RESUME, t, gen, thrown)
    code.word(7)
    code.jump_to(LOOP, 0, check)
    code.patch(jt, code.here())
    if target is not None:
        store_reg(g, code, line, target, t)
