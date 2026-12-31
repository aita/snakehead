# SPDX-License-Identifier: MIT
"""What the VM does as dynamic code does (vmgen.ml): the dynamic operations; sets, and dicts of keys that are no
ints or strs, whose elements are Anys; views of dicts; and bytes, type objects, Flags, jobs and reflection."""

from __future__ import annotations

from base.not_ported import NotPorted
from hir.hir import (
    Builtin,
    Call,
    CBuiltin,
    Enum,
    Expr,
    FuncRef,
    Leaf,
    ListLit,
    TAny,
    TArray,
    TBool,
    TByteArray,
    TBytes,
    TClass,
    TDict,
    TDictView,
    TEnum,
    TFixed,
    TFloat,
    TFrozenSet,
    TInt,
    TIter,
    TList,
    TLiteral,
    TNone,
    TOptional,
    TSet,
    TStr,
    TTuple,
    TTupleOf,
    Ty,
)
from vm.image import Unsupported
from vm.vm_code import BIAS, Code, HandlerRange
from vm.vm_expr import any_box, box_reg, compare, expr, full_order, int_expr, into, native, runtime_call, window
from vm.vm_iter import dict_iterator, dict_walked, item_of, iterator_op
from vm.vm_native_table import KNOWN
from vm.vm_natives import DYN2_OPS, OP_CODES
from vm.vm_ops import BOX, CALL, DLEN, DYN, DYN2, DYNTO, JMP, LOADB, LOADI, LOADK, MOV, NEWLIST, NOT
from vm.vm_types import (
    ANY,
    BOOL,
    INT,
    NONE,
    Gen,
    base_ty,
    classref,
    enum_of,
    generic_class,
    is_adict,
    is_set,
    list_kind,
    reflect_kind,
    resolve,
    ty_name,
    type_index,
    typed_inside,
    union_ok,
    untagged_dict,
)

MAX_DISPLAY = 64

# -- the operations -----------------------------------------------------------------------------------------


def dyn(name: str, ty: Ty, line: int, args: list[Expr]) -> Expr:
    b = Builtin("dynamic", name, None, "form", "", True, True)
    return Expr(Call(CBuiltin(b), args, list(range(len(args)))), ty, line)


def dyn_to(t: Ty, line: int, x: Expr) -> Expr:
    """An Any read as a t."""
    match base_ty(t):
        case TAny():
            return x
        case _:
            return converted(t, t, line, x)


def converted(of: Ty, ty: Ty, line: int, x: Expr) -> Expr:
    return Expr(Call(CBuiltin(Builtin("dynamic_to", "read", of, "form", "", True, False)), [x], [0]), ty, line)


def cmp_op(op: str) -> str:
    match op:
        case "in":
            return "contains"
        case "not_in":
            return "notcontains"
        case "is_not":
            return "isnot"
        case _:
            return op


def typed_tuple(of: Expr, key: Expr) -> Expr | None:
    """The tuple of typed code that key boxes, of 8 items at most, where of is a dict of dynamic code."""
    if not is_adict(of.ty):
        return None
    match key.e:
        case Call(CBuiltin(Builtin("any_box")), [x], _):
            match base_ty(x.ty):
                case TTuple(items) if 0 < len(items) <= 8:
                    return x
                case _:
                    return None
        case _:
            return None


def tuple_key(name: str, args: list[Expr]) -> tuple[int, str] | None:
    """Where the key of an operation on a dict of dynamic code is among args, and the native that looks it up as the
    tuple of typed code that it is (vm/dynamic.inc, TupleKey)."""
    n = len(args)
    if name in ("contains", "notcontains") and n == 2:
        return None if typed_tuple(args[1], args[0]) is None else (0, "dict.tuple_in")
    native_of = ""
    if name == "getitem" and n == 2:
        native_of = "dict.tuple_item"
    elif name == "callmethod:get" and n in (2, 3):
        native_of = "dict.tuple_get"
    elif name == "setitem" and n == 3:
        native_of = "dict.tuple_set"
    elif name == "delitem" and n == 2:
        native_of = "dict.tuple_del"
    if native_of == "" or typed_tuple(args[0], args[1]) is None:
        return None
    return (1, native_of)


def by_tuple(g: Gen, code: Code, line: int, name: str, args: list[Expr], at: int, native_of: str, d: int) -> None:
    """A dict of dynamic code by a tuple of typed code: no tuple of Anys is made to look it up."""
    of = args[0] if at == 1 else args[1]
    given: list[Expr] = []
    kind: Ty = NONE
    for i in range(len(args)):
        key = typed_tuple(of, args[i]) if i == at else None
        if key is None:
            given.append(args[i])
        else:
            given.append(key)
            kind = key.ty
    if name == "callmethod:get" and len(args) == 2:
        given.append(Expr(Leaf("none"), NONE, line))
    n = len(given)
    base = code.temps(n + 1, line)
    for i in range(n):
        into(g, code, given[i], base + i)
    code.abx(LOADI, base + n, type_index(g, kind, line) + BIAS)
    native(g, code, base, n + 1, native_of)
    if name == "notcontains":
        code.abc(NOT, d, base, 0)
    else:
        code.move(d, base)


def dynamic(g: Gen, code: Code, x: Expr, name: str, args: list[Expr], order: list[int], d: int) -> None:
    """A dynamic operation (runtime/vm/dynamic.inc): its arguments (Anys) in a window."""
    line = x.line
    if full_order(len(args), order) == list(range(len(args))):
        by = tuple_key(name, args)
        if by is not None:
            by_tuple(g, code, line, name, args, by[0], by[1], d)
            return
    if name == "boxlist":
        match args[0].ty:
            case TList() if typed_inside(g, args[0].ty):
                # a list of an Enum's members, positions there, or of tuples, whose items are typed words: by its type
                r = expr(g, code, args[0])
                code.abc(BOX, d, r, 0)
                code.word(type_index(g, args[0].ty, line))
                return
            case _:
                pass
    if name == "builtin:dict_of" and len(args) > MAX_DISPLAY:
        long_dict(g, code, line, x.ty, args, d)
        return
    if name == "builtin:set_of" and len(args) > MAX_DISPLAY:
        long_set(g, code, line, x.ty, args, d)
        return
    if name == "reflist":
        match args[0].ty:
            case TSet() | TFrozenSet() | TDict() if not untagged_dict(g, args[0].ty):   # (one of dynamic code already)
                into(g, code, args[0], d)
                return
            case _:
                pass
        # a typed list that something holds, as an Any: by reference (BOX's third form)
        r = expr(g, code, args[0])
        code.abc(BOX, d, r, 2)
        code.word(type_index(g, args[0].ty, line))
        return
    op, sep, rest = name.partition(":")
    if op not in OP_CODES:
        raise Unsupported(f"the dynamic operation {op} in the VM", line)
    k = 0 if sep == "" else 1 + g.image.str_const(rest.encode("utf-8"))
    if len(args) == 2 and op in DYN2_OPS and full_order(2, order) == [0, 1]:
        # two operands read where they are (a variable's register), as a typed operation's
        rx = expr(g, code, args[0])
        ry = expr(g, code, args[1])
        code.abc(DYN2, d, rx, ry)
    else:
        base = window(g, code, line, args, order)
        code.abc(DYN, d, base, len(args))
    code.word(OP_CODES[op] | k << 8)


def long_dict(g: Gen, code: Code, line: int, ty: Ty, args: list[Expr], d: int) -> None:
    """A display of more items than are put in registers at once: in CPython's groups of 17, each after the
    first a dict merged into the first."""
    t = code.temp(line)
    for i in range(0, len(args), 34):
        saved = code.top
        part = t if i == 0 else code.temp(line)
        into(g, code, dyn("builtin:dict_of", ty, line, [any_box(a) for a in args[i : i + 34]]), part)
        if i > 0:
            merge = dyn("ior", ty, line, [code.reg_local(t, ty, line), code.reg_local(part, ty, line)])
            into(g, code, merge, code.temp(line))
        code.top = saved
    code.abc(MOV, d, t, 0)


def long_set(g: Gen, code: Code, line: int, ty: Ty, args: list[Expr], d: int) -> None:
    items = Expr(ListLit([any_box(a) for a in args]), TList(ANY), line)
    into(g, code, dyn("builtin:set", ty, line, [items]), d)


# -- views of dicts --------------------------------------------------------------------------------------------


VIEWS = ["keys", "values", "items", "keys_view", "values_view", "items_view"]


def live_view(t: Ty) -> bool:
    """A view of a typed dict as a value is live: an object of one word, the dict. (A view of a dict of dynamic code
    is a list, its snapshot.)"""
    match base_ty(t):
        case TDictView(_, k, v):
            return not is_adict(TDict(k, v))
        case _:
            return False


def view_of(name: str, ty: Ty, line: int, x: Expr) -> Expr:
    return Expr(Call(CBuiltin(Builtin("dict_view", name, None, "form", "", False, False)), [x], [0]), ty, line)


def is_plain_dict(t: Ty) -> bool:
    match base_ty(t):
        case TDict():
            return not is_adict(t)
        case _:
            return False


def view_dict(x: Expr) -> Expr:
    """The dict a live view reads: d itself for d.keys() written there."""
    match x.e:
        case Call(CBuiltin(Builtin("dict_view")), [d]) if not is_adict(d.ty):
            return d
        case Call(CBuiltin(Builtin("runtime", form="method", cpp=name)), [d]) if is_plain_dict(d.ty) and name in VIEWS:
            return d
        case _:
            pass
    match base_ty(x.ty):
        case TDictView(_, k, v):
            return view_of("$dict", TDict(k, v), x.line, x)
        case _:
            return x


def view_list(x: Expr) -> Expr:
    """A view's elements now, as a list (what a function of an iterable takes)."""
    match base_ty(x.ty):
        case TDictView("keys", k, _):
            return view_of("$keys", TList(k), x.line, view_dict(x))
        case TDictView("values", _, v):
            return view_of("$values", TList(v), x.line, view_dict(x))
        case TDictView(_, k, v):
            return view_of("$items", TList(TTuple((k, v))), x.line, view_dict(x))
        case _:
            return x


def view_set(g: Gen, line: int, x: Expr) -> Expr:
    """A live view as a set of dynamic code (its == and set operators: keys and items as sets)."""
    if not live_view(x.ty):
        return x
    items = view_list(x)
    match items.ty:
        case TList(e):
            return dyn("builtin:set", TSet(e), line, [boxed_elements(g, line, items)])
        case _:
            return x


def boxed_elements(g: Gen, line: int, x: Expr) -> Expr:
    """A list whose elements dynamic code reads as Anys: a typed list of tuples (or of other values a word does
    not box by itself) as a new list of them boxed."""
    match x.ty:
        case TList(t):
            match base_ty(t):
                case TTuple() | TTupleOf() | TOptional() | TList():
                    boxed = True
                case _:
                    boxed = enum_of(g, t) is not None
            if boxed:
                of = int_expr(type_index(g, t, line), x.line)
                return runtime_call("snakehead::list_boxed", TList(ANY), line, [x, of])
            return x
        case _:
            return x


def compare_views(g: Gen, code: Code, line: int, op: str, a: Expr, b: Expr, d: int) -> bool:
    """A comparison with a view; False: neither is one."""
    if op in ("in", "not_in") and live_view(b.ty):
        match base_ty(b.ty):
            case TDictView("keys"):
                compare(g, code, line, op, a, view_dict(b), d)
            case _:
                compare(g, code, line, op, a, view_list(b), d)
        return True
    if op not in ("eq", "ne") or not (live_view(a.ty) or live_view(b.ty)):
        return False
    if is_values(a.ty) or is_values(b.ty):
        # a values view equals only itself
        compare(g, code, line, "is" if op == "eq" else "is_not", a, b, d)
    else:
        right = view_set(g, line, b)
        compare(g, code, line, op, view_set(g, line, a), right, d)
    return True


def is_values(t: Ty) -> bool:
    match base_ty(t):
        case TDictView("values"):
            return True
        case _:
            return False


def is_items(t: Ty) -> bool:
    match base_ty(t):
        case TDictView("items"):
            return True
        case _:
            return False


def key_value(t: Ty) -> tuple[Ty, Ty]:
    match t:
        case TDict(k, v):
            return (k, v)
        case _:
            return (ANY, ANY)


def adict_view(line: int, view: str, x: Expr) -> Expr:
    """A dict of dynamic code's keys, values or items, as the list a view is in the VM."""
    k, v = key_value(x.ty)
    elt: Ty = TTuple((k, v))
    if view == "keys":
        elt = k
    elif view == "values":
        elt = v
    call = dyn("callmethod:" + view, ANY, line, [x])
    return dyn_to(TList(elt), line, dyn("builtin:list", ANY, line, [call]))


# -- the built-ins of sets, dicts of dynamic code and views --------------------------------------------------------


def keeps_view(b: Builtin) -> bool:
    match b.op:
        case "len" | "contains" | "print" | "str" | "repr" | "dict_view" | "any_box":
            return True
        case "iterator_op":
            return b.name == "iter"
        case "runtime":
            return b.cpp in ("snakehead::view_eq", "snakehead::reversed_view", "snakehead::iter_view") or (
                b.form == "method" and b.cpp in ("mapping", "contains")
            )
        case _:
            return False


def view_name(name: str) -> str:
    match name:
        case "keys" | "keys_view":
            return "keys"
        case "values" | "values_view":
            return "values"
        case _:
            return "items"


def special(g: Gen, code: Code, x: Expr, b: Builtin, args: list[Expr], order: list[int], d: int) -> bool:
    """The built-in on a set, a dict of dynamic code or a view; False: it is on none."""
    line = x.line
    first: Ty = NONE
    if len(args) > 0:
        first = args[0].ty
    adict = is_adict(first)
    match b.op:
        case "dict" if is_adict(x.ty):
            if len(args) > MAX_DISPLAY:
                long_dict(g, code, line, x.ty, args, d)
            else:
                into(g, code, dyn("builtin:dict_of", x.ty, line, [any_box(a) for a in args]), d)
        case "dict_merge" if is_adict(x.ty):
            into(g, code, dyn("ior", x.ty, line, args), d)  # {**d, ...}: d's entries into the dict being made
        case "dict_set" if adict:
            if len(order) > 0 and order[0] == 0:
                into(g, code, dyn("setitem", NONE, line, [args[0], any_box(args[1]), any_box(args[2])]), d)
            else:
                # the value first, as CPython evaluates d[k] = v
                rv = expr(g, code, args[2])
                value = code.reg_local(rv, args[2].ty, line)
                into(g, code, dyn("setitem", NONE, line, [args[0], any_box(args[1]), any_box(value)]), d)
        case "del_item" if adict:
            into(g, code, dyn("delitem", NONE, line, [args[0], any_box(args[1])]), d)
        case "len" if adict or is_set(first):
            into(g, code, dyn("len", INT, line, [args[0]]), d)
        case "len" if live_view(first):
            r = expr(g, code, view_dict(args[0]))
            code.abc(DLEN, d, r, 0)
        case "dict_view" if adict:
            into(g, code, adict_view(line, view_name(b.name), args[0]), d)
        case "set" if is_set(x.ty):
            if len(args) == 0:
                into(g, code, dyn("builtin:set", x.ty, line, []), d)
            elif len(args) > MAX_DISPLAY:
                long_set(g, code, line, x.ty, args, d)
            else:
                name = "builtin:set_ofc" if b.cpp == "snakehead::set_constant" else "builtin:set_of"
                into(g, code, dyn(name, x.ty, line, [any_box(a) for a in args]), d)
        case "sorted" if is_set(first):
            into(g, code, converted(x.ty, x.ty, line, dyn("builtin:sorted", ANY, line, [args[0]])), d)
        case "frozenset":
            into(g, code, dyn("builtin:frozenset", x.ty, line, [boxed_elements(g, line, args[0])]), d)
        case "runtime" if b.form == "method":
            return special_method(g, code, x, b.cpp, args, adict, d)
        case "runtime":
            return special_function(g, code, x, b.cpp, args, d)
        case _:
            return False
    return True


def special_method(g: Gen, code: Code, x: Expr, cpp: str, given: list[Expr], adict: bool, d: int) -> bool:
    line = x.line
    if cpp == "mapping" and live_view(given[0].ty):
        into(g, code, view_dict(given[0]), d)
        return True
    if cpp == "mapping" and len(given) == 1:
        walked = dict_walked(given[0])
        if walked is not None and walked[1] == 0 and is_adict(walked[0].ty):
            into(g, code, walked[0], d)
            return True
    if cpp == "contains" and is_items(given[0].ty):
        # (k, v) in d.items(): of a dict of dynamic code's keys, k looked up; of another, whose keys run no code of
        # the program, the list of its items searched
        walked = dict_walked(given[0])
        if walked is not None and walked[1] == 2 and is_adict(walked[0].ty):
            items = dyn("callmethod:items", ANY, line, [walked[0]])
            into(g, code, dyn("contains", BOOL, line, [any_box(given[1]), items]), d)
        else:
            compare(g, code, line, "in", given[1], view_list(given[0]), d)
        return True
    if adict and cpp in VIEWS:
        into(g, code, adict_view(line, view_name(cpp), given[0]), d)
        return True
    if not adict and not is_set(given[0].ty):
        return False
    name = "get" if cpp == "get_or_none" else cpp
    args = given
    if name == "pop_or_none":
        name = "pop"
        args = given + [Expr(Leaf("none"), NONE, given[0].line)]
    call = dyn("callmethod:" + name, ANY, line, args[:1] + [any_box(a) for a in args[1:]])
    match base_ty(x.ty):
        case TNone() | TAny():
            into(g, code, call, d)
        case _:
            into(g, code, converted(x.ty, x.ty, line, call), d)
    return True


def special_function(g: Gen, code: Code, x: Expr, cpp: str, args: list[Expr], d: int) -> bool:
    line = x.line
    match cpp:
        case "snakehead::view_eq":
            compare(g, code, line, "eq", args[0], args[1], d)
        case "snakehead::reversed_view" if live_view(args[0].ty):
            # reversed() of a view: from the dict's last entry, live, as CPython's reverse iterator
            mode = 2
            match base_ty(args[0].ty):
                case TDictView("keys"):
                    mode = 0
                case TDictView("values"):
                    mode = 1
                case _:
                    pass
            dict_iterator(g, code, line, "dictrev", view_dict(args[0]), mode, item_of(g, x.ty), d)
        case "snakehead::reversed_view":
            # a view of a dict the VM keeps as an Any (its keys tuples, say): a list there
            elt = x.ty
            match base_ty(x.ty):
                case TIter(e):
                    elt = e
                case _:
                    pass
            iterator_op(g, code, x, "reversed", [Expr(args[0].e, TList(elt), args[0].line)], [0], d)
        case "snakehead::set_of":
            into(g, code, dyn("builtin:set", x.ty, line, [boxed_elements(g, line, args[0])]), d)
        case "snakehead::set_of_keys":
            into(g, code, dyn("builtin:set_keys", x.ty, line, [boxed_elements(g, line, args[0])]), d)
        case _:
            return False
    return True


def set_inplace(g: Gen, code: Code, line: int, op: str, cur: Expr, x: Expr) -> None:
    """s op= t of sets: in place, s still the same set."""
    base = code.temps(3, line)
    into(g, code, cur, base)
    into(g, code, x, base + 1)
    code.abx(LOADI, base + 2, set_code(line, op) + BIAS)
    native(g, code, base, 3, "set.inplace")


def set_code(line: int, op: str) -> int:
    match op:
        case "bitor":
            return 0
        case "bitand":
            return 1
        case "sub":
            return 2
        case "bitxor":
            return 3
        case _:
            raise Unsupported("this set operator in the VM", line)


def set_arith(g: Gen, code: Code, line: int, op: str, a: Expr, b: Expr, d: int) -> None:
    left = a
    right = b
    if live_view(a.ty) or live_view(b.ty):
        right = view_set(g, line, b)
        left = view_set(g, line, a)
    name = ["or", "and", "sub", "xor"][set_code(line, op)]
    into(g, code, dyn(name, ANY, line, [left, right]), d)


# -- bytes ---------------------------------------------------------------------------------------------------------


def is_bytes(t: Ty) -> bool:
    match base_ty(t):
        case TBytes() | TByteArray():
            return True
        case _:
            return False


def raw_native(t: Ty, name: str) -> str:
    """The native of an array (arr.name) or of a bytes or a bytearray (b.name)."""
    match base_ty(t):
        case TArray():
            return "arr." + name
        case _:
            return "b." + name


def bytes_native(g: Gen, code: Code, line: int, name: str, args: list[Expr], order: list[int], d: int) -> None:
    """A bytes or bytearray native: the arguments in their order, then a word flagging those omitted (None)."""
    if name not in KNOWN:
        raise Unsupported(f"the built-in {name} in the VM", line)
    n = len(args)
    base = code.temps(n + 1, line)
    flags = 0
    for i in full_order(n, order):
        match args[i].e:
            case Leaf("none"):
                flags |= 1 << i
                code.abx(LOADI, base + i, BIAS)
            case _:
                into(g, code, args[i], base + i)
    code.abx(LOADI, base + n, flags + BIAS)
    native(g, code, base, n + 1, name)
    code.move(d, base)


def bytes_method(g: Gen, code: Code, line: int, name: str, args: list[Expr], order: list[int], d: int) -> None:
    end = ""
    if len(args) > 1:
        # (a byte given as an int: its own native; extend() of a list of ints)
        match base_ty(args[1].ty):
            case TInt() if name in ("find", "index", "count", "contains"):
                end = "_i"
            case TList() if name == "extend":
                end = "_ints"
            case _:
                pass
    bytes_native(g, code, line, f"b.{name}{end}", args, order, d)


# -- type objects, hash() ----------------------------------------------------------------------------------------------


def seen_type(t: Ty) -> Ty:
    """A type as type() and a type object see it: base_ty's but an enum, a set and a dict as they are."""
    b = base_ty(t)
    match b:
        case TInt() | TAny():
            pass
        case _:
            return b
    match t:
        case TEnum() | TSet() | TFrozenSet() | TDict():
            return t
        case TLiteral(of, _):
            match of:
                case TEnum():
                    return of
                case _:
                    return base_ty(of)
        case _:
            return b


def type_ref(g: Gen, code: Code, line: int, t: Ty, d: int) -> None:
    """A type object of a type named when compiling."""
    # (a variable's register, whose type a loaded image is held to, takes no number)
    at = d
    if any(r == d for r in code.vars.values()):
        at = code.temps(1, line)
    known = 0
    match t:
        case TInt() | TFixed():
            known = 1
        case TFloat():
            known = 2
        case TBool():
            known = 3
        case TStr():
            known = 4
        case TNone():
            known = 5
        case TList():
            known = 6
        case TDict():
            known = 7
        case TSet() | TFrozenSet():
            known = 8
        case TTuple():
            known = 9
        case TBytes():
            known = 10
        case TByteArray():
            known = 11
        case TClass(i) if not generic_class(g.program.classes[i]):
            code.abx(LOADI, at, classref(g, g.program.classes[i]) + BIAS)
            native(g, code, at, 1, "type.ref")
            code.move(d, at)
            return
        case TEnum(i):
            base = code.temps(2, line)
            code.abx(LOADI, base, type_index(g, t, line) + BIAS)
            module = g.python_names.get(g.program.enums[i].module, "")
            code.abx(LOADK, base + 1, g.image.str_const(b"__main__" if module == "" else module.encode("utf-8")))
            native(g, code, base, 2, "type.enum")
            code.move(d, base)
            return
        case _:
            raise Unsupported("this type as a value in the VM", line)
    code.abx(LOADI, at, BIAS - known)
    native(g, code, at, 1, "type.ref")
    code.move(d, at)


def hashable(g: Gen, t: Ty) -> bool:
    match t:
        case TFrozenSet() | TBytes() | TFixed():
            return True
        case _:
            pass
    match base_ty(t):
        case TInt() | TFloat() | TBool() | TStr() | TNone():
            return enum_of(g, t) is None
        case TTuple(ts):
            return all(hashable(g, u) for u in ts)
        case _:
            return False


def hash_of(g: Gen, code: Code, line: int, x: Expr, t: Ty, d: int) -> None:
    """hash(x): CPython's, of x boxed."""
    if not hashable(g, t):
        raise Unsupported("hash() of this in the VM", line)
    r = expr(g, code, x)
    w = code.temp(line)
    box_reg(g, code, line, t, r, w)
    native(g, code, w, 1, "hash")
    code.move(d, w)


# -- Flags --------------------------------------------------------------------------------------------------------------


def flag_bits(e: Enum) -> int:
    bits = 0
    for _, v in e.members:
        if isinstance(v, int):
            bits |= v
    return bits


def flag_members(g: Gen, code: Code, line: int, e: Enum, d: int) -> None:
    """A Flag's members of one bit, a list of their values."""
    bits: list[int] = []
    for _, v in e.members:
        if isinstance(v, int) and v > 0 and v & v - 1 == 0:
            bits.append(v)
    base = code.temps(max(len(bits), 1), line)
    for i, k in enumerate(bits):
        code.abx(LOADK, base + i, g.image.int_const(k))
    code.abc(NEWLIST, d, base, len(bits))
    code.word(1)


def flag_of_value(g: Gen, code: Code, line: int, e: Enum, x: Expr, d: int) -> None:
    """A Flag of a value: the value, when its bits are members' (any of an IntFlag's not negative)."""
    base = code.temps(4, line)
    into(g, code, x, base)
    code.abx(LOADK, base + 1, g.image.int_const(flag_bits(e)))
    code.abc(LOADB, base + 2, 1 if e.kind == "int_flag" else 0, 0)
    code.abx(LOADK, base + 3, g.image.str_const(e.name.encode("utf-8")))
    native(g, code, base, 4, "flag.of")
    code.move(d, base)


def enum_arg(g: Gen, line: int, x: Expr) -> Enum:
    match x.ty:
        case TEnum(i):
            return g.program.enums[i]
        case _:
            raise Unsupported("a Flag's operation on this in the VM", line)


def flag_function(g: Gen, code: Code, line: int, name: str, x: Expr, d: int) -> None:
    e = enum_arg(g, line, x)
    if name == "enum_invert_":
        base = code.temps(3, line)
        into(g, code, x, base)
        code.abx(LOADK, base + 1, g.image.int_const(flag_bits(e)))
        code.abc(LOADB, base + 2, 1 if e.kind == "int_flag" else 0, 0)
        native(g, code, base, 3, "flag.invert")
    else:
        # the members of one bit a Flag value has, in definition order
        base = code.temps(2, line)
        into(g, code, x, base)
        flag_members(g, code, line, e, base + 1)
        native(g, code, base, 2, "flag.members")
    code.move(d, base)


# -- jobs ----------------------------------------------------------------------------------------------------------------


def job_submit(g: Gen, code: Code, line: int, args: list[Expr], d: int) -> None:
    """A job, run at its submit on the caller's thread: its value or the exception that left it kept in its Future."""
    link = ""
    match args[1].e:
        case FuncRef(f) if not f.host:
            link = f"{f.module}.{f.name}"
        case _:
            raise Unsupported("this job in the VM", line)
    rest = args[2:]
    # (the call's window last: the function's frame starts there)
    rex = expr(g, code, args[0])
    fut = code.temps(2, line)
    code.abc(MOV, fut, rex, 0)
    n = len(rest)
    base = code.temps(max(n, 1), line)
    for i, a in enumerate(rest):
        into(g, code, a, base + i)
    native(g, code, fut, 1, "job.new")
    start = code.here()
    code.abc(CALL, base, n, 0)
    code.word(g.image.funcrefs.intern(link))
    stop = code.here()
    code.abc(MOV, fut + 1, base, 0)
    w = code.temps(2, line)
    code.abc(MOV, w, fut, 0)
    code.abc(MOV, w + 1, fut + 1, 0)
    native(g, code, w, 2, "job.set")
    over = code.jump(JMP, 0)
    e = code.temp(line)
    code.handlers.append(HandlerRange(start, stop, code.here(), -1, e))
    failed = code.temps(2, line)
    code.abc(MOV, failed, fut, 0)
    code.abc(MOV, failed + 1, e, 0)
    native(g, code, failed, 2, "job.fail")
    code.patch(over, code.here())
    code.move(d, fut)


# -- reflection --------------------------------------------------------------------------------------------------------------


FIXED = ["i8", "i16", "i32", "i64", "u8", "u16", "u32", "u64", "f32", "f64"]


def reflect(g: Gen, code: Code, x: Expr, name: str, of: Ty | None, args: list[Expr], order: list[int], d: int) -> None:
    line = x.line
    if name in ("vars", "hasattr", "getattr", "getattr_or", "setattr", "set"):
        w = window(g, code, line, args, order)
        native(g, code, w, len(args), "reflect." + name)
        code.move(d, w)
        return
    if of is None:
        raise NotPorted("reflect's fields()")
    t = resolve(g, of)
    if name in ("get_list", "get_dict"):
        # the object, the name and the container's text (what the field's declared type is compared with)
        w = code.temps(3, line)
        for i, a in enumerate(args):
            into(g, code, a, w + i)
        code.abx(LOADK, w + 2, g.image.str_const(ty_name(g, t).encode("utf-8")))
        native(g, code, w, 3, "reflect." + name)
        code.move(d, w)
        return
    # the record (or the object and the name), T's type, and what reflect.get() wants (its Kind's position, a fixed
    # width, None allowed); an Any converted to the result's type, or (tags) a list of T
    width = 255
    match t:
        case TFixed(shape):
            width = FIXED.index(shape)
        case _:
            pass
    kind = reflect_kind(g, t)[0]
    n = len(args)
    w = code.temps(n + 4, line)
    for i, a in enumerate(args):
        into(g, code, a, w + i)
    code.abx(LOADI, w + n, type_index(g, t, line) + BIAS)
    code.abx(LOADI, w + n + 1, kind + BIAS)
    code.abx(LOADI, w + n + 2, width + BIAS)
    code.abx(LOADI, w + n + 3, (list_kind(t) if name == "tags" else 1 if name == "get_optional" else 0) + BIAS)
    native(g, code, w, n + 4, "reflect." + name)
    match base_ty(x.ty):
        case TAny():
            plain = True
        case _:
            plain = name == "tags" or union_ok(g, x.ty)
    if plain:
        code.move(d, w)
    else:
        code.abc(DYNTO, d, w, 0)
        code.word(type_index(g, x.ty, line))
