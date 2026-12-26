# SPDX-License-Identifier: MIT
"""Walking dicts by position, and the generators the compiler writes for iter(), map(), zip() and their like
(vmgen.ml, iter_generator)."""

from __future__ import annotations

from hir.hir import (
    Builtin,
    Call,
    CBuiltin,
    Expr,
    TBool,
    TDict,
    TDictView,
    TFunc,
    TGen,
    TIter,
    TList,
    TTuple,
    Ty,
)
from vm.image import Unsupported
from vm.vm_code import BIAS, Code, Frame, HandlerRange, emit_func
from vm.vm_expr import into, lget, native, window
from vm.vm_ops import (
    ADDI,
    CALL,
    CALLF,
    DLEN,
    DYNTO,
    GEN,
    JF,
    JFGEI,
    JFLTI,
    JT,
    LLEN,
    LOADI,
    LOADNIL,
    LOOP,
    MOV,
    NEWTUP,
    RERAISE,
    RESUME,
    RET0,
    SUBI,
    TRUTH,
    YIELD,
)
from vm.vm_types import (
    ANY,
    INT,
    Gen,
    adict_kv,
    base_ty,
    is_adict,
    is_typed_dict,
    resolve,
    tagged,
    tuple_type,
    ty_names,
    type_index,
)


def view_mode(name: str) -> int:
    match name:
        case "keys" | "keys_view" | "$keys":
            return 0
        case "values" | "values_view" | "$values":
            return 1
        case _:
            return 2


def is_dict(t: Ty) -> bool:
    return is_adict(t) or is_typed_dict(t)


def dict_walked(x: Expr) -> tuple[Expr, int] | None:
    """A for loop's dict walked by position: the dict and what each step gives (0 its key, 1 its value, 2 the
    pair), for a dict or a view."""
    if is_dict(x.ty):
        return (x, 0)
    match x.e:
        case Call(CBuiltin(Builtin("dict_view", view)), [d], _) if is_dict(d.ty):
            return (d, view_mode(view))
        case Call(CBuiltin(Builtin("runtime", form="method", cpp=name)), [d], _) if is_dict(d.ty):
            if name in ("keys", "values", "items", "keys_view", "values_view", "items_view"):
                return (d, view_mode(name))
        case _:
            pass
    match base_ty(x.ty):
        case TDictView(view, k, v) if tagged() or not is_adict(TDict(k, v)):
            of = Builtin("dict_view", "$dict", None, "form", "", False, False)
            return (Expr(Call(CBuiltin(of), [x], [0]), TDict(k, v), x.line), view_mode(view))
        case _:
            return None


def dict_walk_head(g: Gen, code: Code, line: int, w: int, mode: int, ty: Ty, size: int = -1) -> tuple[int, int, int]:
    """The head of a walk over the dict in register w (w + 1 .. w + 3 its state, set here): the loop's top, the
    jump out at its end (to patch), and the register of the step's item."""
    if size >= 0:
        code.abc(MOV, w + 3, size, 0)  # its size when iter() made the iterator
    else:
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
    if mode == 2 and tagged() and is_adict(ty):
        held_items(g, code, line, ty, c)
    elif mode == 2:
        match base_ty(ty):
            case TDict(key, value):
                pair = type_index(g, TTuple((key, value)), line)
            case _:
                pass
    if not (mode == 2 and tagged() and is_adict(ty)):
        code.abx(LOADI, c + 3, pair + BIAS)
    native(g, code, c, 4, "dict.item_at")
    walked_item(g, code, line, mode, ty, c)
    return (top, jf, c)


def held_items(g: Gen, code: Code, line: int, ty: Ty, c: int) -> None:
    """dict.item_at's mode 3: the (key, value) tuple of a dict whose keys and values are Anys, as typed code has one."""
    held = adict_kv(ty)
    pair = TTuple((ANY, ANY) if held is None else held)
    code.abx(LOADI, c + 2, 3 + BIAS)
    code.abx(LOADI, c + 3, type_index(g, pair, line) + BIAS)


def walked_item(g: Gen, code: Code, line: int, mode: int, ty: Ty, c: int) -> None:
    """What dict.item_at gives of a dict of dynamic code's keys, Anys, in register c: as its static type."""
    held = adict_kv(ty)
    if held is None or (tagged() and mode == 2):
        return
    elt: Ty = TTuple(held)
    if mode == 0:
        elt = held[0]
    elif mode == 1:
        elt = held[1]
    if base_ty(elt) != ANY:
        code.abc(DYNTO, c, c, 5 if tagged() else 0)
        code.word(type_index(g, elt, line))


# -- the generators ------------------------------------------------------------------------------------------


def item_of(g: Gen, t: Ty) -> Ty:
    match base_ty(t):
        case TIter(e):
            return resolve(g, e)
        case b:
            return b


def is_generator(t: Ty) -> bool:
    match base_ty(t):
        case TIter() | TGen():
            return True
        case _:
            return False


def is_list(t: Ty) -> bool:
    match base_ty(t):
        case TList():
            return True
        case _:
            return False


def iterator_op(g: Gen, code: Code, x: Expr, op: str, args: list[Expr], order: list[int], d: int) -> None:
    line = x.line
    if op == "borrow":
        into(g, code, args[0], d)
        return
    y = item_of(g, x.ty)
    if op == "iter" and len(args) == 1:
        walked = dict_walked(args[0])
        if walked is not None:
            dict_iterator(g, code, line, "dictiter", walked[0], walked[1], y, d)
            return
    # the generators it reads that it owns (closed with it), not one held elsewhere (borrowed)
    owned = [is_generator(a.ty) and not borrowed(a) for a in args]
    tys = [resolve(g, a.ty) for a in args]
    if op == "reversed" and len(args) == 1 and is_list(args[0].ty):
        # its length now, the second argument
        link = request_iter(g, line, op, tys + [INT], owned + [False], y)
        base = code.temps(2, line)
        into(g, code, args[0], base)
        code.abc(LLEN, base + 1, base, 0)
        code.abc(CALL, base, 2, 0)
    else:
        link = request_iter(g, line, op, tys, owned, y)
        base = window(g, code, line, args, order)
        code.abc(CALL, base, len(args), 0)
    code.word(g.image.funcrefs.intern(link))
    code.move(d, base)


def borrowed(x: Expr) -> bool:
    match x.e:
        case Call(CBuiltin(Builtin("iterator_op", "borrow"))):
            return True
        case _:
            return False


def dict_iterator(g: Gen, code: Code, line: int, op: str, of: Expr, mode: int, y: Ty, d: int) -> None:
    """iter() or reversed() of a dict's view: given the dict, its size now, which each step compares, and for
    reversed() the end of its entries now."""
    backwards = op == "dictrev"
    n = 3 if backwards else 2
    tys = [resolve(g, of.ty)]
    for _ in range(n - 1):
        tys.append(INT)
    link = request_iter(g, line, f"{op}{mode}", tys, [False for _ in range(n)], y)
    base = code.temps(n, line)
    into(g, code, of, base)
    if backwards:
        code.abc(MOV, base + 1, base, 0)
        native(g, code, base + 1, 1, "dict.end_pos")
        code.abc(MOV, base + 2, base + 1, 0)
    code.abc(DLEN, base + 1, base, 0)
    code.abc(CALL, base, n, 0)
    code.word(g.image.funcrefs.intern(link))
    code.move(d, base)


def request_iter(g: Gen, line: int, op: str, tys: list[Ty], owned: list[bool], y: Ty) -> str:
    """The link of the generator for these arguments, written where it is the first of its kind."""
    marks = "".join(["+" if o else "-" for o in owned])
    link = f"${op}{marks}[{ty_names(g, tuple(tys + [y]))}]"
    if link not in g.requested:
        g.requested[link] = True
        code = iter_generator(g, line, op, tys, owned, y)
        emit_func(g, Frame(link, op, op, "", 0, len(tys), [], TIter(y)), code)
    return link


class Walk:
    """A generator being written: the generators it reads, and the jumps out at its end."""

    def __init__(self, code: Code, sent: int) -> None:
        self.code = code
        self.sent = sent
        self.ends: list[int] = []
        # where the program's code runs: an exception from it does not end the iterator, as CPython's
        # (a handler of class -2; image version 29)
        self.calls: list[tuple[int, int]] = []

    def next_of(self, r: int) -> int:
        """The next value of the generator in register r (its end: to this generator's end)."""
        t = self.code.temps(2, 0)
        start = self.code.here()
        self.code.abc(RESUME, t, r, self.sent)
        self.code.word(1)
        self.calls.append((start, self.code.here()))
        self.ends.append(self.code.jump(JT, t + 1))
        return t

    def let_go(self, owned: list[bool]) -> None:
        for i, o in enumerate(owned):
            if o:
                t = self.code.temps(2, 0)
                self.code.abc(RESUME, t, i, i)
                self.code.word(5)


def iter_generator(g: Gen, line: int, op: str, tys: list[Ty], owned: list[bool], y: Ty) -> Code:
    """Its parameters are the built-in's arguments. It has no lines (a traceback leaves it out, as CPython's shows
    no frame of the C code of map()...); its registers are traced conservatively."""
    code = Code()
    code.abc(GEN, 0, 0, 0)
    n = len(tys)
    for _ in range(n):
        code.temp(0)
    one = code.temp(0)
    code.abx(LOADI, one, 1 + BIAS)
    sent = code.temp(0)
    code.abc(LOADNIL, sent, 0, 0)
    walk = Walk(code, sent)
    top = code.here()
    match op:
        case "dictiter0" | "dictiter1" | "dictiter2":
            w = code.temps(4, 0)
            code.abc(MOV, w, 0, 0)
            again, out, item = dict_walk_head(g, code, line, w, int(op[8:]), tys[0], 1)
            walk.ends.append(out)
            code.abc(YIELD, item, 0, 0)
            code.abc(ADDI, w + 1, w + 1, one)
            code.abc(SUBI, w + 2, w + 2, one)
            code.jump_to(LOOP, 0, again)
        case "dictrev0" | "dictrev1" | "dictrev2":
            dict_backwards(g, code, walk, int(op[7:]), tys[0], line)
        case "iter" if n == 1 and is_list(tys[0]):
            i = code.temp(0)
            size = code.temp(0)
            x = code.temp(0)
            code.abx(LOADI, i, BIAS)
            again = code.here()
            code.abc(LLEN, size, 0, 0)
            walk.ends.append(code.jump_words(JFLTI, i, size, 0))
            code.abc(lget(element(tys[0])), x, 0, i)
            code.abc(ADDI, i, i, one)
            code.abc(YIELD, x, 0, 0)
            code.jump_to(LOOP, 0, again)
        case "reversed" if n == 2 and is_list(tys[0]):
            # from the last item as reversed() found it; each step reads the list again, as CPython's
            # reverse iterator
            i = code.temp(0)
            size = code.temp(0)
            zero = code.temp(0)
            x = code.temp(0)
            code.abc(SUBI, i, 1, one)
            code.abx(LOADI, zero, BIAS)
            again = code.here()
            walk.ends.append(code.jump_words(JFGEI, i, zero, 0))
            code.abc(LLEN, size, 0, 0)
            walk.ends.append(code.jump_words(JFLTI, i, size, 0))
            code.abc(lget(element(tys[0])), x, 0, i)
            code.abc(SUBI, i, i, one)
            code.abc(YIELD, x, 0, 0)
            code.jump_to(LOOP, 0, again)
        case "map":
            base = code.temps(n, 0)
            for k in range(1, n):
                t = walk.next_of(k)
                code.abc(MOV, base + k, t, 0)
            code.abc(MOV, base, 0, 0)
            start = code.here()
            code.abc(CALLF, base, n - 1, 0)
            walk.calls.append((start, code.here()))
            code.abc(YIELD, base, 0, 0)
            code.jump_to(LOOP, 0, top)
        case "zip":
            base = code.temps(n, 0)
            for k in range(n):
                t = walk.next_of(k)
                code.abc(MOV, base + k, t, 0)
            x = code.temp(0)
            code.abc(NEWTUP, x, base, n)
            code.word(tuple_type(g, y, line))
            code.abc(YIELD, x, 0, 0)
            code.jump_to(LOOP, 0, top)
        case "enumerate" if n == 2:
            base = code.temps(2, 0)
            t = walk.next_of(0)
            code.abc(MOV, base + 1, t, 0)
            code.abc(MOV, base, 1, 0)
            code.abc(ADDI, 1, 1, one)
            x = code.temp(0)
            code.abc(NEWTUP, x, base, 2)
            code.word(tuple_type(g, y, line))
            code.abc(YIELD, x, 0, 0)
            code.jump_to(LOOP, 0, top)
        case "filter" | "filter_true":
            t = walk.next_of(1 if op == "filter" else 0)
            x = code.temp(0)
            code.abc(MOV, x, t, 0)
            c = code.temps(2, 0)
            tested = y
            if op == "filter":
                code.abc(MOV, c, 0, 0)
                code.abc(MOV, c + 1, x, 0)
                start = code.here()
                code.abc(CALLF, c, 1, 0)
                walk.calls.append((start, code.here()))
                match tys[0]:
                    case TFunc(_, r):
                        tested = r
                    case _:
                        pass
            else:
                code.abc(MOV, c, x, 0)
            match base_ty(tested):
                case TBool():
                    pass
                case _:
                    code.abc(TRUTH, c, c, 0)
                    code.word(type_index(g, tested, line))
            skip = code.jump(JF, c)
            code.abc(YIELD, x, 0, 0)
            code.patch(skip, code.here())
            code.jump_to(LOOP, 0, top)
        case _:
            raise Unsupported(f"the iterator {op} of these in the VM", line)
    stop = code.here()
    for start, end in walk.calls:
        code.handlers.append(HandlerRange(start, end, top, -2, 0))
    # its end, its close and an exception leaving it let go of the generators it owns, as CPython's drop of
    # the iterator closes them
    code.patch_here(walk.ends)
    walk.let_go(owned)
    code.abc(RET0, 0, 0, 0)
    if any(owned):
        e = code.temp(0)
        # (from the instruction before the loop: where a close finds one that went on)
        code.handlers.append(HandlerRange(top - 1, stop, code.here(), -1, e))
        walk.let_go(owned)
        code.abc(RERAISE, e, 0, 0)
    return code


def element(t: Ty) -> Ty:
    match base_ty(t):
        case TList(e):
            return e
        case b:
            return b


def dict_backwards(g: Gen, code: Code, walk: Walk, mode: int, ty: Ty, line: int) -> None:
    # w the dict, w + 1 the position, w + 2 its size when reversed() began
    w = code.temps(3, 0)
    code.abc(MOV, w, 0, 0)
    code.abc(MOV, w + 2, 1, 0)
    zero = code.temp(0)
    code.abx(LOADI, zero, BIAS)
    c = code.temps(4, 0)
    code.abc(MOV, w + 1, 2, 0)
    top = code.here()
    for k in range(3):
        code.abc(MOV, c + k, w + k, 0)
    native(g, code, c, 3, "dict.prev_pos")
    code.abc(MOV, w + 1, c, 0)
    walk.ends.append(code.jump_words(JFGEI, w + 1, zero, 0))
    code.abc(MOV, c, w, 0)
    code.abc(MOV, c + 1, w + 1, 0)
    code.abx(LOADI, c + 2, mode + BIAS)
    pair = 0
    match base_ty(ty):
        case TDict(k_ty, v_ty) if mode == 2:
            pair = type_index(g, TTuple((k_ty, v_ty)), line)
        case _:
            pass
    if mode == 2 and tagged() and is_adict(ty):
        held_items(g, code, line, ty, c)
    else:
        code.abx(LOADI, c + 3, pair + BIAS)
    native(g, code, c, 4, "dict.item_at")
    walked_item(g, code, line, mode, ty, c)
    code.abc(YIELD, c, 0, 0)
    code.jump_to(LOOP, 0, top)
