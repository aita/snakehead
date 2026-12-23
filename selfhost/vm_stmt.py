# SPDX-License-Identifier: MIT
"""The code of the statements (vmgen.ml, "statements")."""

from __future__ import annotations

from hir import (
    Arith,
    Assign,
    AugField,
    AugIndex,
    AugLocal,
    Await,
    BaseInit,
    Builtin,
    Call,
    CallValue,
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
    Local,
    Raise,
    Return,
    SetField,
    SetIndex,
    Simple,
    Stmt,
    TByteArray,
    TBytes,
    TDict,
    TDictView,
    TList,
    Try,
    TStr,
    TTuple,
    TTupleOf,
    Ty,
    Unpack,
    Var,
    While,
    With,
    Yield,
    YieldFrom,
)
from image import NotPorted, Unsupported
from vm_code import BIAS, Close, Code, Final, Handled, HandlerRange, Loop
from vm_expr import (
    expr,
    full_order,
    get_op,
    into,
    jump_unless,
    key_there,
    lget,
    load_int,
    lset,
    native,
    object_class,
    str_expr,
    window,
)
from vm_layout import dc_link, family_tracked, field_index, mlink
from vm_ops import (
    ADDI,
    CALL,
    DGET,
    DLEN,
    DSET,
    FORGT,
    FORLT,
    JFGEI,
    JFGTI,
    JFLTI,
    JMP,
    JT,
    LLEN,
    LOADI,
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
)
from vm_types import Gen, base_ty, classref, dict_key_ok, global_index, is_adict, is_set, type_index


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


def is_bytearray(t: Ty) -> bool:
    match base_ty(t):
        case TByteArray():
            return True
        case _:
            return False


def is_typed_dict(t: Ty) -> bool:
    match t:
        case TDict(k, _):
            return dict_key_ok(k)
        case _:
            return False


def in_place(g: Gen, code: Code, line: int, op: str, cur: Expr, x: Expr) -> None:
    """xs += ys and xs *= n of a list, d |= e of a dict: the object itself changed (an alias sees it)."""
    name = "dict.update" if op == "bitor" else "list.extend" if op == "add" else "list.irepeat"
    base = code.temps(2, line)
    into(g, code, cur, base)
    into(g, code, x, base + 1)
    native(g, code, base, 2, name)


def stmt(g: Gen, code: Code, s: Stmt) -> None:
    line = s.line
    code.at_line(line)
    saved = code.top
    match s.s:
        case Assign(v, x):
            assign(g, code, line, v, x)
        case AugLocal(v, op, x):
            cur = Expr(Local(v), v.ty, line)
            if is_set(v.ty):
                raise NotPorted("sets")
            if is_bytearray(v.ty) and op in ("add", "mult"):
                raise NotPorted("bytes")
            if (is_list(v.ty) and op in ("add", "mult")) or (is_typed_dict(v.ty) and op == "bitor"):
                in_place(g, code, line, op, cur, x)
            else:
                assign(g, code, line, v, Expr(Arith(op, cur, x), v.ty, line))
        case AugIndex(c, i, op, x):
            aug_index(g, code, line, c, i, op, x)
        case SetIndex(c, i, x):
            if is_adict(c.ty):
                raise NotPorted("dicts of other keys")
            if is_bytearray(c.ty):
                raise NotPorted("bytes")
            rv = expr(g, code, x)
            rc = expr(g, code, c)
            ri = expr(g, code, i)
            store_item(line, code, c.ty, rc, ri, rv)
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
                run_cleanups(g, code, len(code.cleanups))
                code.abc(RET0, 0, 0, 0)
            else:
                # the finally bodies around run first; the value is kept in its register
                r = expr(g, code, value)
                kept = code.temp(line)
                code.abc(MOV, kept, r, 0)
                run_cleanups(g, code, len(code.cleanups))
                code.abc(RET, kept, 0, 0)
        case Simple("break"):
            loop = code.loops[-1]
            run_cleanups(g, code, len(code.cleanups) - loop.finally_depth)
            loop.breaks.append(code.jump(JMP, 0))
        case Simple("continue"):
            loop = code.loops[-1]
            run_cleanups(g, code, len(code.cleanups) - loop.finally_depth)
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
        case SetField(o, x, owner, f):
            held = object_class(g, owner, o)
            if held is None:
                base = window(g, code, line, [o, str_expr(f.name, line), x], [2, 0, 1])
                native(g, code, base, 3, "attr.set")
                t = code.temp(line)
                code.move(t, base)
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
            code.word(g.image.funcrefs.intern(dc_link(g, m.cls) if m.cls.dinit is m else mlink(m)))
        case With():
            raise NotPorted("with")
        case Yield() | YieldFrom() | Await():
            raise NotPorted("generators")
    code.top = saved


def aug_field(g: Gen, code: Code, line: int, o: Expr, f: FieldRec, op: str, x: Expr, owner: Cls) -> None:
    k = object_class(g, owner, o)
    if k is None:
        raise NotPorted("a Protocol's field changed in place")
    ro = expr(g, code, o)
    t = code.temp(line)
    i = field_index(line, k, f.name)
    code.abc(get_op(g, o, f.name), t, ro, i)
    cur = code.reg_local(t, f.ty, line)
    r = code.temp(line)
    if is_set(f.ty):
        raise NotPorted("sets")
    if is_bytearray(f.ty) and op in ("add", "mult"):
        raise NotPorted("bytes")
    if (is_list(f.ty) and op in ("add", "mult")) or (is_typed_dict(f.ty) and op == "bitor"):
        # (a list's and a dict's own in-place operator: the object read, changed, stored back, as
        # CPython's, even where x rebinds the field)
        in_place(g, code, line, op, cur, x)
        code.abc(MOV, r, t, 0)
    else:
        into(g, code, Expr(Arith(op, cur, x), f.ty, line), r)
    code.abc(SETFS if family_tracked(g, k) else SETF, ro, i, r)


def store_item(line: int, code: Code, t: Ty, rc: int, ri: int, rv: int) -> None:
    match base_ty(t):
        case TList(e):
            code.abc(lset(e), rc, ri, rv)
        case TDict():
            code.abc(DSET, rc, ri, rv)
        case _:
            raise Unsupported("storing into this in the VM", line)


def aug_index(g: Gen, code: Code, line: int, c: Expr, i: Expr, op: str, x: Expr) -> None:
    if is_adict(c.ty):
        raise NotPorted("dicts of other keys")
    if is_bytearray(c.ty):
        raise NotPorted("bytes")
    elt = item_type(c.ty)
    if elt is None:
        raise Unsupported("this[...] op= in the VM", line)
    if is_set(elt):
        raise NotPorted("sets")
    if is_list(elt) and op in ("add", "mult"):
        in_place(g, code, line, op, Expr(Index(c, i), elt, line), x)
        return
    rc = expr(g, code, c)
    ri = expr(g, code, i)
    key_there(g, code, line, c.ty, rc, ri)
    t = code.temp(line)
    code.abc(lget(elt) if is_list(c.ty) else DGET, t, rc, ri)
    cur = code.named_reg(-1000 - t, t, elt, line)
    r = code.temp(line)
    into(g, code, Expr(Arith(op, cur, x), elt, line), r)
    store_item(line, code, c.ty, rc, ri, r)


def unpack(g: Gen, code: Code, line: int, vs: list[Var], x: Expr) -> None:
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
                code.abc(lget(e), t, whole, k)
            case _:
                raise Unsupported("unpacking this in the VM", line)
        step_var(g, code, line, v, t)


# -- loops ------------------------------------------------------------------------------------------------


def open_loop(code: Code) -> Loop:
    loop = Loop(len(code.cleanups))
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


def view_mode(name: str) -> int:
    match name:
        case "keys" | "keys_view" | "$keys":
            return 0
        case "values" | "values_view" | "$values":
            return 1
        case _:
            return 2


def dict_walked(x: Expr) -> tuple[Expr, int] | None:
    """A for loop's dict walked by position (a typed dict's, not dynamic code's): the dict and what each step
    gives (0 its key, 1 its value, 2 the pair), for a dict or a view."""
    if is_typed_dict(x.ty):
        return (x, 0)
    match x.e:
        case Call(CBuiltin(Builtin("dict_view", view)), [d], _) if is_typed_dict(d.ty):
            return (d, view_mode(view))
        case Call(CBuiltin(Builtin("runtime", form="method", cpp=name)), [d], _) if is_typed_dict(d.ty):
            if name in ("keys", "values", "items", "keys_view", "values_view", "items_view"):
                return (d, view_mode(name))
        case _:
            pass
    match base_ty(x.ty):
        case TDictView():
            raise NotPorted("dict views held")
        case _:
            return None


def for_dict(g: Gen, code: Code, line: int, v: Var, d: Expr, mode: int, body: list[Stmt]) -> None:
    """Over a dict or a view of one, by position in its entries as CPython's dictiter (dict.next_pos): a key
    deleted and another added go on; its size checked at each step."""
    w = code.temps(4, line)
    into(g, code, d, w)
    top, jf, item = dict_walk_head(g, code, line, w, mode, d.ty)
    step_var(g, code, line, v, item)
    one = code.temp(line)
    code.abx(LOADI, one, 1 + BIAS)
    loop = open_loop(code)
    stmts(g, code, body)
    code.patch_here(loop.conts)
    code.abc(ADDI, w + 1, w + 1, one)
    code.abc(SUBI, w + 2, w + 2, one)
    code.jump_to(LOOP, 0, top)
    code.loops.pop()
    code.patch(jf, code.here())
    code.patch_here(loop.breaks)


def dict_walk_head(g: Gen, code: Code, line: int, w: int, mode: int, ty: Ty) -> tuple[int, int, int]:
    """The head of a walk over the dict in register w (w + 1 .. w + 3 its state, set here): the loop's top, the
    jump out at its end (to patch), and the register of the step's item."""
    code.abc(DLEN, w + 3, w, 0)
    code.abx(LOADI, w + 1, BIAS)
    code.abc(MOV, w + 2, w + 3, 0)
    zero = code.temp(line)
    code.abx(LOADI, zero, BIAS)
    c = code.temps(4, line)
    top = code.here()
    for k in range(4):
        code.abc(MOV, c + k, w + k, 0)
    native(g, code, c, 4, "dict.next_pos")
    code.abc(MOV, w + 1, c, 0)
    jf = code.jump_words(JFGEI, w + 1, zero, 0)
    code.abc(MOV, c, w, 0)
    code.abc(MOV, c + 1, w + 1, 0)
    code.abx(LOADI, c + 2, mode + BIAS)
    pair = 0
    if mode == 2:
        match base_ty(ty):
            case TDict(key, value):
                pair = type_index(g, TTuple((key, value)), line)
            case _:
                pass
    code.abx(LOADI, c + 3, pair + BIAS)
    native(g, code, c, 4, "dict.item_at")
    return (top, jf, c)


def for_list(g: Gen, code: Code, line: int, v: Var, x: Expr, body: list[Stmt]) -> None:
    walked = dict_walked(x)
    if walked is not None:
        for_dict(g, code, line, v, walked[0], walked[1], body)
        return
    text = False
    get = SGET
    match base_ty(x.ty):
        case TBytes() | TByteArray():
            raise NotPorted("bytes")
        case TList(e) | TTupleOf(e):
            get = lget(e)
        case TStr():
            text = True
        case _:
            if is_adict(x.ty):
                raise NotPorted("dicts of other keys")
            raise Unsupported("a for loop over this in the VM", line)
    seq = code.temp(line)
    into(g, code, x, seq)
    i = code.temp(line)
    code.abx(LOADI, i, BIAS)
    one = code.temp(line)
    code.abx(LOADI, one, 1 + BIAS)
    n = code.temp(line)
    t = code.temp(line)
    top = code.here()
    code.abc(STRLEN if text else LLEN, n, seq, 0)
    jf = code.jump_words(JFLTI, i, n, 0)
    if v.is_global:
        code.abc(get, t, seq, i)
        code.abx(SETG, t, global_index(g, v, line))
    else:
        code.abc(get, code.reg_of(v, line), seq, i)
    loop = open_loop(code)
    stmts(g, code, body)
    code.patch_here(loop.conts)
    code.abc(ADDI, i, i, one)
    code.jump_to(LOOP, 0, top)
    code.loops.pop()
    code.patch(jf, code.here())
    code.patch_here(loop.breaks)


def for_iter(g: Gen, code: Code, line: int, v: Var, iterable: Expr, body: list[Stmt]) -> None:
    """Over a generator: a generator call (closed when the loop is left early, as CPython closes the one the
    loop held), or one held elsewhere (left open)."""
    x = iterable
    owned = False
    match iterable.e:
        case Call(CBuiltin(Builtin("iterator_op", "borrow")), [held], _):
            x = held
        case Call() | CallValue():
            owned = True
        case _:
            pass
    gen = code.temp(line)
    into(g, code, x, gen)
    sent = code.temp(line)
    code.abc(LOADNIL, sent, 0, 0)
    t = code.temps(2, line)
    if owned:
        code.cleanups.append(Close(gen))
    top = code.here()
    code.abc(RESUME, t, gen, sent)
    code.word(1)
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
        code.cleanups.pop()
    code.patch_here(loop.breaks)
    if owned:
        # a break lands here too: let go of it (nothing to do when it ended)
        code.abc(RESUME, t, gen, sent)
        code.word(5)
        # an exception leaving the loop lets go of it too, then goes on
        over = code.jump(JMP, 0)
        e = code.temp(line)
        code.handlers.append(HandlerRange(top, end, code.here(), -1, e))
        code.abc(RESUME, t, gen, sent)
        code.word(5)
        code.abc(RERAISE, e, 0, 0)
        code.patch(over, code.here())


# -- exceptions ----------------------------------------------------------------------------------------------


def run_cleanups(g: Gen, code: Code, n: int) -> None:
    """The innermost n cleanups, innermost first (a return, break or continue leaving them)."""
    saved = code.cleanups
    for k in range(n):
        at = len(saved) - 1 - k
        code.cleanups = saved[:at]
        match saved[at]:
            case Final(body):
                stmts(g, code, body)
            case Close(reg):
                t = code.temps(2, 0)
                code.abc(RESUME, t, reg, reg)
                code.word(5)
            case Handled(reg):
                handling_leave(g, code, 0, reg)
            case _:
                raise NotPorted("with")
    code.cleanups = saved


def handling_leave(g: Gen, code: Code, line: int, previous: int) -> None:
    w = code.temp(line)
    code.abc(MOV, w, previous, 0)
    native(g, code, w, 1, "exc.leave")


def handling(g: Gen, code: Code, line: int, e: int, body: list[Stmt]) -> None:
    """The exception in register e is the one being handled while body runs, and what was handled before is
    again after it, however it is left: at its end, by a jump (a cleanup), or by an exception."""
    previous = code.temp(line)
    w = code.temp(line)
    code.abc(MOV, w, e, 0)
    native(g, code, w, 1, "exc.enter")
    code.abc(MOV, previous, w, 0)
    code.cleanups.append(Handled(previous))
    start = code.here()
    stmts(g, code, body)
    stop = code.here()
    code.cleanups.pop()
    handling_leave(g, code, line, previous)
    if stop > start:
        over = code.jump(JMP, 0)
        again = code.temp(line)
        code.handlers.append(HandlerRange(start, stop, code.here(), -1, again))
        handling_leave(g, code, line, previous)
        code.abc(RERAISE, again, 0, 0)
        code.patch(over, code.here())


def try_(g: Gen, code: Code, line: int, body: list[Stmt], hs: list[Handler], orelse: list[Stmt], final: list[Stmt]) -> None:
    start = code.here()
    if len(final) > 0:
        code.cleanups.append(Final(final))
    stmts(g, code, body)
    end = code.here()
    to_else = code.jump(JMP, 0)
    ends: list[int] = []
    for h in hs:
        target = code.here()
        reg = code.temp(line) if h.var is None else code.reg_of(h.var, line)
        for c in h.classes:
            cls = -1 if c.builtin and c.name == "BaseException" else classref(g, c)
            code.handlers.append(HandlerRange(start, end, target, cls, reg))
        handling(g, code, line, reg, h.body)
        ends.append(code.jump(JMP, 0))
    code.patch(to_else, code.here())
    stmts(g, code, orelse)
    code.patch_here(ends)
    if len(final) > 0:
        code.cleanups.pop()
        region_end = code.here()
        # normal completion: the finally, then on
        stmts(g, code, final)
        over = code.jump(JMP, 0)
        # any exception in the body, the handlers or else: the finally, then raised again
        e = code.temp(line)
        code.handlers.append(HandlerRange(start, region_end, code.here(), -1, e))
        handling(g, code, line, e, final)
        code.abc(RERAISE, e, 0, 0)
        code.patch(over, code.here())
