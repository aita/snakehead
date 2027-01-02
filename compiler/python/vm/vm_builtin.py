# SPDX-License-Identifier: MIT
"""The code of the calls of built-ins (vmgen.ml, `builtin`)."""

from __future__ import annotations

from base.not_ported import NotPorted
from hir.hir import (
    BoolOp,
    Builtin,
    Call,
    CBuiltin,
    CMethod,
    Expr,
    FloatLit,
    IntLit,
    Items,
    Leaf,
    ListLit,
    Not,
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
    TFunc,
    TGen,
    TInt,
    TIter,
    TList,
    TLiteral,
    TNone,
    TOptional,
    TStr,
    TTuple,
    TTupleOf,
    TUnion,
    TVar,
    Ty,
    find_method,
    generic_of,
    is_exception_class,
)
from vm.image import Unsupported
from vm.vm_code import BIAS, LENT, Code
from vm.vm_dyn import (
    bytes_method,
    bytes_native,
    dyn,
    dynamic,
    flag_function,
    flag_members,
    flag_of_value,
    hash_of,
    job_submit,
    keeps_view,
    live_view,
    raw_native,
    reflect,
    special,
    view_list,
)
from vm.vm_expr import (
    any_box,
    box_reg,
    compare,
    construct,
    expr,
    fixed_call,
    full_order,
    in_dynamic,
    int_expr,
    into,
    is_boxed_type,
    is_tuple_list,
    key_there,
    lappend,
    lists_in_tuple,
    narrowed_tuple,
    native,
    read_place,
    str_expr,
    to_str,
    typed_items,
    union_member,
    window,
)
from vm.vm_iter import dict_iterator, dict_walked, item_of, iterator_op, request_iter
from vm.vm_layout import field_index
from vm.vm_native_table import CALLS, KNOWN
from vm.vm_ops import (
    ABSF,
    ABSI,
    ANYIS,
    BOX,
    CALL,
    CHECK,
    DDEL,
    DITEMS,
    DIVI,
    DKEYS,
    DLEN,
    DSET,
    DVALUES,
    DYNTO,
    EXCSTR,
    F2I,
    FDIVI,
    GETF,
    I2F,
    IS,
    JF,
    JMP,
    LFIND,
    LLEN,
    LOADB,
    LOADI,
    LOADK,
    LOADNIL,
    LSLICE,
    MODF,
    MODI,
    MOV,
    NEW,
    NEWDICT,
    NEWEXC,
    NEWTUP,
    PARSEF,
    PARSEI,
    PRINT,
    REPR,
    RESUME,
    SLICE,
    STRLEN,
    TGET,
    TOSTR,
    UNBOX,
)
from vm.vm_types import (
    ANY,
    INT,
    KF,
    KI,
    KR,
    NONE,
    Gen,
    base_ty,
    classref,
    dict_kind,
    elt_of,
    enum_of,
    fixed_width,
    is_bool,
    is_flag,
    is_int,
    is_str,
    items_type,
    kind_of,
    list_kind,
    param_type,
    py_name,
    tuple_type,
    test_type,
    type_index,
    union_boxes,
    union_ok,
)

# The standard modules over a C library: Stdmods.native_modules
NATIVE_MODULES = ["zlib", "sqlite3", "hashlib", "bz2", "lzma", "zstd", "socket", "ssl"]

# The math natives' parameters: f a float, i an int (runtime/include/snakehead/modules.hpp)
MATH = {
    "math_1": "ffii",
    "log_of": "ff",
    "whole": "f",
    "c_hypot": "ff",
    "nextafter_steps": "ffi",
    "sqrt": "f",
    "exp": "f",
    "exp2": "f",
    "expm1": "f",
    "log": "f",
    "log2": "f",
    "log10": "f",
    "log1p": "f",
    "sin": "f",
    "cos": "f",
    "tan": "f",
    "asin": "f",
    "acos": "f",
    "atan": "f",
    "sinh": "f",
    "cosh": "f",
    "tanh": "f",
    "asinh": "f",
    "acosh": "f",
    "atanh": "f",
    "cbrt": "f",
    "erf": "f",
    "erfc": "f",
    "fabs": "f",
    "atan2": "ff",
    "copysign": "ff",
    "gamma": "f",
    "lgamma": "f",
    "fmod": "ff",
    "remainder": "ff",
    "pow": "ff",
    "fma": "fff",
    "hypot2": "ff",
    "hypot3": "fff",
    "ldexp": "fi",
    "frexp_mantissa": "f",
    "frexp_exponent": "f",
    "modf_fraction": "f",
    "modf_integer": "f",
    "floor": "f",
    "ceil": "f",
    "trunc": "f",
    "isnan": "f",
    "isinf": "f",
    "isfinite": "f",
    "nextafter": "ff",
    "ulp": "f",
    "gcd2": "ii",
}


def one(g: Gen, code: Code, op: int, a: Expr, d: int) -> None:
    r = expr(g, code, a)
    code.abc(op, d, r, 0)


def param_hash(g: Gen, t: Ty | None, x: Expr, line: int) -> Expr | None:
    """The call of __hash__ of a type parameter's value that is an object here, for hash(x)."""
    match t, base_ty(x.ty):
        case TVar(), TClass(i):
            m = find_method(g.program.classes[i], "__hash__")
            return None if m is None else Expr(Call(CMethod(m), [x], [0]), INT, line)
        case _:
            return None


def native_call(g: Gen, code: Code, line: int, name: str, args: list[Expr], order: list[int], d: int) -> None:
    base = window(g, code, line, args, order)
    native(g, code, base, len(args), name)
    code.move(d, base)


def orderable(t: Ty) -> bool:
    match base_ty(t):
        case TInt() | TFloat() | TBool() | TStr():
            return True
        case TTuple(ts):
            return all(orderable(u) for u in ts)
        case TList(e) | TTupleOf(e):
            return orderable(e)
        case _:
            return False


def suffix(line: int, t: Ty) -> str:
    k = kind_of(t)
    if k == KI:
        return "_i"
    if k == KF:
        return "_f"
    if is_str(t):
        return "_s"
    if orderable(t):
        return "_t"
    raise Unsupported("this element type in the VM", line)


def ordered_call(g: Gen, code: Code, line: int, name: str, elt: Ty, args: list[Expr], order: list[int], d: int) -> None:
    """The native `name` for elements of type elt: one ending in _t takes the type's index last."""
    end = suffix(line, elt)
    if end == "_t":
        typed_call(g, code, line, name + end, elt, args, order, d)
    else:
        native_call(g, code, line, name + end, args, order, d)


def typed_call(g: Gen, code: Code, line: int, name: str, elt: Ty, args: list[Expr], order: list[int], d: int) -> None:
    n = len(args)
    base = code.temps(n + 1, line)
    for i in full_order(n, order):
        into(g, code, args[i], base + i)
    code.abx(LOADI, base + n, type_index(g, elt, line) + BIAS)
    native(g, code, base, n + 1, name)
    code.move(d, base)


def list_item(t: Ty) -> Ty:
    match base_ty(t):
        case TList(e):
            return e
        case b:
            return b


def is_none_lit(x: Expr) -> bool:
    match x.e:
        case Leaf("none"):
            return True
        case _:
            return False


def is_sized_seq(t: Ty) -> bool:
    match base_ty(t):
        case TList() | TTupleOf():
            return True
        case _:
            return False


def whole_of_float(bits: str) -> Builtin:
    match bits:
        case "snakehead::trunc_bits":
            return Builtin("float_to_int", "", None, "form", "", True, False)
        case "snakehead::round_bits":
            return Builtin("round", "", None, "form", "", True, False)
        case "snakehead::floor_bits":
            return Builtin("runtime", "", None, "function", "snakehead::math::floor", True, False)
        case _:
            return Builtin("runtime", "", None, "function", "snakehead::math::ceil", True, False)


def builtin(g: Gen, code: Code, x: Expr, b: Builtin, given: list[Expr], order: list[int], d: int) -> None:
    line = x.line
    args = given if keeps_view(b) else [view_list(a) if live_view(a.ty) else a for a in given]
    if special(g, code, x, b, args, order, d):
        return
    match b.op:
        case "print":
            print_(g, code, line, b, args, d)
        case "len":
            len_(g, code, line, args[0], d)
        case "parse_int":
            one(g, code, PARSEI, args[0], d)
        case "parse_int_base":
            native_call(g, code, line, "int_base", args, order, d)
        case "parse_float":
            one(g, code, PARSEF, args[0], d)
        case "float_to_int":
            one(g, code, F2I, args[0], d)
        case "abs":
            one(g, code, ABSF if kind_of(args[0].ty) == KF else ABSI, args[0], d)
        case "round" | "ord" | "chr" | "range_last" | "pow_mod" | "third_party_notices":
            native_call(g, code, line, b.op, args, order, d)
        case "random_seed":
            native_call(g, code, line, "random.seed", args, order, d)
        case "random_random":
            native_call(g, code, line, "random.random", args, order, d)
        case "round_digits":
            floats = b.of is not None and kind_of(b.of) == KF
            native_call(g, code, line, "round_f_digits" if floats else "round_i_digits", args, order, d)
        case "wrap_fixed":
            match args[0].e:
                case IntLit() if b.name == "i64":
                    into(g, code, args[0], d)  # a literal of 64 bits: itself
                case Call(
                    CBuiltin(
                        Builtin(
                            "runtime",
                            cpp=(
                                "snakehead::floor_bits"
                                | "snakehead::ceil_bits"
                                | "snakehead::trunc_bits"
                                | "snakehead::round_bits"
                            ) as name,
                        )
                    ),
                    [y],
                ):
                    # the int of a float inside the conversion: whole, then wrapped
                    whole = Expr(Call(CBuiltin(whole_of_float(name)), [y], [0]), TInt(), args[0].line)
                    builtin(g, code, x, b, [whole], [0], d)
                case _:
                    fixed_call(g, code, line, fixed_width(TFixed(b.name)), 11, args[0], None, d)
        case "store_fixed":
            if b.name == "f32":
                native_call(g, code, line, "fixed.f32", args, order, d)
            else:
                into(g, code, args[0], d)
        case "append":
            rl = expr(g, code, args[0])
            rx = expr(g, code, args[1])
            lappend(code, elt_of(line, args[0].ty), rl, rx)
        case "contains":
            compare(g, code, line, "not_in" if b.flag else "in", args[1], args[0], d)
        case "dict":
            dict_display(g, code, line, x.ty, args, d)
        case "dict_set":
            dict_set(g, code, line, args, order)
        case "dict_merge":
            native_call(g, code, line, "dict.merge", args, order, d)
        case "del_item":
            del_item(g, code, line, args[0], args[1], d)
        case "str":
            to_str(g, code, args[0], d)
        case "repr":
            r = expr(g, code, args[0])
            code.abc(REPR, d, r, 0)
            code.word(type_index(g, args[0].ty, line))
        case "str_slice":
            rs = expr(g, code, args[0])
            base = code.temps(2, line)
            into(g, code, args[1], base)
            into(g, code, args[2], base + 1)
            code.abc(SLICE if is_str(args[0].ty) else LSLICE, d, rs, base)
        case "assert_fail":
            t = code.temp(line)
            code.abc(LOADB, t, 0, 0)
            if len(args) == 1:
                r = expr(g, code, args[0])
                code.abc(CHECK, t, r, 1)
            else:
                code.abc(CHECK, t, 0, 0)
        case "dict_view" if b.name == "$dict":
            native_call(g, code, line, "view.dict", args, order, d)
        case "dict_view" if live_view(x.ty) and not b.name.startswith("$"):
            native_call(g, code, line, "view.new", args, order, d)
        case "dict_view":
            dict_view(g, code, line, b.name, args[0], d)
        case "divmod":
            divmod_(g, code, line, x.ty, b, args, d)
        case "enum_name" | "enum_value":
            enum_part(g, code, line, b.op, args, order, d)
        case "enum_all" if is_flag(g.program.enums[b.ref]):
            flag_members(g, code, line, g.program.enums[b.ref], d)
        case "enum_of" if is_flag(g.program.enums[b.ref]):
            flag_of_value(g, code, line, g.program.enums[b.ref], args[0], d)
        case "enum_of" | "enum_named" | "enum_all":
            if is_flag(g.program.enums[b.ref]):
                raise Unsupported("a Flag by name in the VM", line)
            typed_call(
                g,
                code,
                line,
                {"enum_of": "enum.of_t", "enum_named": "enum.named_t", "enum_all": "enum.all_t"}[b.op],
                TEnum(b.ref),
                args,
                order,
                d,
            )
        case "any_box":
            if b.name == "held" and is_tuple_list(base_ty(args[0].ty)):
                into(g, code, args[0], d)
            else:
                box(g, code, line, args[0], d)
        case "dynamic":
            dynamic(g, code, x, b.name, args, order, d)
        case "dynamic_to" if b.of is not None:
            read = scalar_or_none(b.of, args[0])
            r = expr(g, code, args[0] if read is None else read)
            code.abc(DYNTO, d, r, LENT.index(b.name))
            code.word(type_index(g, b.of, line) if read is None else param_type(g, b.of, line))
        case "hash" if b.of is not None:
            hashed = param_hash(g, b.of, args[0], line)
            if hashed is None:
                hash_of(g, code, line, args[0], b.of, d)
            else:
                native_call(g, code, line, "hash_result", [hashed], [0], d)
        case "reflect":
            reflect(g, code, x, b.name, b.of, args, order, d)
        case "executor_new":
            native_call(g, code, line, "exec.new", args, order, d)
        case "job_op":
            native_call(g, code, line, "exec.shutdown" if b.name == "shutdown" else "job." + b.name, args, order, d)
        case "job_submit":
            job_submit(g, code, line, args, d)
        case "iterator_op":
            iterator_op(g, code, x, b.name, args, order, d)
        case "generator_op" if b.name == "copy":
            native_call(g, code, line, "gen.copy", args, order, d)
        case "generator_op":
            generator_op(g, code, x, b.name, args, d)
        case "any_is" if isinstance(b.of, TLiteral) and isinstance(b.of.base, TInt) and len(b.of.values) == 0:
            # type(x) is int, as isinstance() and no bool where the program has no Enum whose members are ints
            if any(m.dynamic and m.name == "_enum" for m in g.program.modules):
                into(g, code, dyn("builtin:typeis", TBool(), line, [args[0], str_expr("int", line)]), d)
            else:
                no_bool = Expr(Not(any_is(args[0], TBool())), TBool(), line)
                into(g, code, Expr(BoolOp([any_is(args[0], TInt()), no_bool], True), TBool(), line), d)
        case "any_is" if b.of is not None:
            c, w = any_what(g, line, b.of)
            r = expr(g, code, args[0])
            code.abc(ANYIS, d, r, c)
            code.word(w)
        case "is_type" if b.of is not None:
            r = expr(g, code, args[0])
            match b.of:
                case TClass(i):
                    code.abc(ANYIS, d, r, 1)
                    code.word(classref(g, g.program.classes[i]))
                case of:
                    code.abc(ANYIS, d, r, 2)
                    code.word(test_type(g, of, line))
        case "any_get" if b.of is not None:
            c, w = any_what(g, line, b.of)
            place = read_place(args[0])
            where = 0 if place == "a value" else 1 + g.image.str_const(place.encode("utf-8"))
            r = expr(g, code, args[0])
            code.abc(UNBOX, d, r, c)
            code.word(w)
            code.word(where)
        case "narrow" if b.of is not None and narrows(g, args[0].ty, b.of):
            # (an Any, a union's Any word, or an object narrowed to a subclass: one check, UNBOX's)
            c, w = any_what(g, line, b.of)
            r = expr(g, code, args[0])
            code.abc(UNBOX, d, r, c | 2)
            code.word(w)
            code.word(0)
        case "class_object":
            # (made for the call: no __init__ runs on it)
            made = g.program.classes[b.ref]
            if is_exception_class(made):
                code.abc(NEWEXC, d, 0, 0)
                code.word(classref(g, made))
            else:
                code.abx(NEW, d, classref(g, made))
        case "runtime":
            runtime(g, code, x, b, args, order, d)
        case op:
            raise Unsupported(f"the built-in {op} in the VM", line)


def any_is(x: Expr, t: Ty) -> Expr:
    b = Builtin("any_is", "", t, "form", "", False, False)
    return Expr(Call(CBuiltin(b), [x], [0]), TBool(), x.line)


def any_what(g: Gen, line: int, t: Ty) -> tuple[int, int]:
    """An Any's test or read: a type of the table (0) or a classref (1)."""
    match base_ty(t):
        case TClass(i):
            return (1, classref(g, g.program.classes[i]))
        case TInt() | TFloat() | TBool() | TStr() | TBytes() | TByteArray() | TList() | TDict() | TTupleOf() | TNone():
            return (0, type_index(g, t, line))
        case _:
            raise Unsupported("an Any narrowed to this in the VM", line)


def narrows(g: Gen, t: Ty, to: Ty) -> bool:
    if union_ok(g, t):
        return True
    match base_ty(t), base_ty(to):
        case TAny(), _:
            return True
        case ((TClass() | TOptional(TClass())), TClass(i)):
            return generic_of(g.program.classes[i]).kind != "protocol"
        case _:
            return False


def generator_op(g: Gen, code: Code, x: Expr, op: str, args: list[Expr], d: int) -> None:
    line = x.line
    gen = expr(g, code, args[0])
    base = code.temps(2, line)
    sent = code.temp(line)
    match op:
        case "next":
            code.abc(LOADNIL, sent, 0, 0)
            code.abc(RESUME, base, gen, sent)
            code.word(0)
        case "next_or":
            # the default is evaluated first, as any argument
            otherwise = code.temp(line)
            into(g, code, args[1], otherwise)
            code.abc(LOADNIL, sent, 0, 0)
            code.abc(RESUME, base, gen, sent)
            code.word(1)
            j = code.jump(JF, base + 1)
            code.abc(MOV, base, otherwise, 0)
            over = code.jump(JMP, 0)
            code.patch(j, code.here())
            # next(g, d) of a union of what g yields and d's type: the value yielded boxed
            y: Ty = ANY
            match base_ty(args[0].ty):
                case TIter(e) | TGen(e, _, _):
                    y = e
                case _:
                    pass
            if union_ok(g, x.ty) and not union_ok(g, y):
                box_reg(g, code, line, y, base, base)
            code.patch(over, code.here())
        case "send" | "throw":
            into(g, code, args[1], sent)
            code.abc(RESUME, base, gen, sent)
            code.word(2 if op == "send" else 3)
        case "close":
            code.abc(RESUME, base, gen, sent)
            code.word(4)
        case _:
            raise Unsupported(f"the generator operation {op} in the VM", line)
    code.move(d, base)


def type_name(g: Gen, code: Code, line: int, args: list[Expr], order: list[int], d: int) -> None:
    """type(x).__name__: of a value whose type is known, of an object, of a type object."""
    match args[0].e:
        case Test("type_of", x):
            match base_ty(x.ty):
                case TInt() | TFloat() | TBool() | TStr() | TNone() if enum_of(g, x.ty) is None and not is_flag_type(g, x.ty):
                    code.abx(LOADK, d, g.image.str_const(py_name(g, x.ty).encode("utf-8")))
                    return
                case TClass() | TOptional(TClass()):
                    base = window(g, code, line, [x], [0])
                    native(g, code, base, 1, "type.name")
                    code.move(d, base)
                    return
                case _:
                    pass
        case _:
            pass
    native_call(g, code, line, "tdesc.name", args, order, d)


def is_flag_type(g: Gen, t: Ty) -> bool:
    match t:
        case TEnum(i):
            return is_flag(g.program.enums[i])
        case _:
            return False


def enum_part(g: Gen, code: Code, line: int, op: str, args: list[Expr], order: list[int], d: int) -> None:
    if enum_of(g, args[0].ty) is not None:
        typed_call(g, code, line, "enum.name_t" if op == "enum_name" else "enum.value_t", args[0].ty, args, order, d)
    elif op == "enum_value":
        into(g, code, args[0], d)  # (a Flag is its value)
    else:
        raise Unsupported("the built-in an enum's name in the VM", line)


def print_(g: Gen, code: Code, line: int, b: Builtin, args: list[Expr], d: int) -> None:
    values = args[2:] if b.sep_end else args
    n = len(values)
    base = code.temps(n + (2 if b.sep_end else 0), line)
    # all the arguments first, then their text: print(xs, xs.pop()) shows xs after the pop
    for i, a in enumerate(values):
        into(g, code, a, base + i)
    for i, a in enumerate(values):
        if not is_str(a.ty):
            code.abc(TOSTR, base + i, base + i, 0)
            code.word(type_index(g, a.ty, a.line))
    if b.sep_end:
        into(g, code, args[0], base + n)
        into(g, code, args[1], base + n + 1)
    code.abc(PRINT, base, n, (1 if b.flag else 0) | (2 if b.sep_end else 0))


def len_(g: Gen, code: Code, line: int, a: Expr, d: int) -> None:
    narrowed = narrowed_tuple(a)
    if narrowed is not None:
        into(g, code, dyn("len", INT, line, [narrowed]), d)
        return
    match base_ty(a.ty):
        case TList() | TTupleOf():
            one(g, code, LLEN, a, d)
        case TStr():
            one(g, code, STRLEN, a, d)
        case TDict():
            one(g, code, DLEN, a, d)
        case TTuple(ts):
            code.abx(LOADI, d, len(ts) + BIAS)
        case TBytes() | TByteArray() | TArray():
            bytes_native(g, code, line, raw_native(a.ty, "len"), [a], [0], d)
        case _:
            raise Unsupported("len() of this in the VM", line)


def dict_display(g: Gen, code: Code, line: int, ty: Ty, args: list[Expr], d: int) -> None:
    key_kind = 0
    value_kind = 0
    match base_ty(ty):
        case TDict(k, v):
            key_kind = 1 if is_str(k) else 0
            value_kind = list_kind(v) + 1  # so that the collector traces the values by it
        case _:
            raise Unsupported("a dict whose keys are not ints or strs in the VM", line)
    # as CPython makes it, where its entries move later depending on it: up to 15 items in a table
    # sized for them (B: 2 or 4 more for one of 16 or 32 slots); more, in groups of 17, each after
    # the first a dict of its own merged in
    items = len(args) // 2
    t = code.temp(line)
    code.abc(NEWDICT, t, key_kind + table_size(items), value_kind)
    at = 2 * (items if items <= 15 else min(items, 17))
    dict_items(g, code, t, args[:at])
    while at < len(args):
        saved = code.top
        base = code.temps(2, line)
        code.abc(NEWDICT, base + 1, key_kind + table_size(items - at // 2), value_kind)
        dict_items(g, code, base + 1, args[at : at + 34])
        code.abc(MOV, base, t, 0)
        native(g, code, base, 2, "dict.update")
        code.top = saved
        at += 34
    code.abc(MOV, d, t, 0)


def table_size(items: int) -> int:
    """What NEWDICT's B says of the table of a display of so many items."""
    if items < 6 or items > 15:
        return 0
    return 2 if items < 11 else 4


def dict_items(g: Gen, code: Code, t: int, args: list[Expr]) -> None:
    for i in range(0, len(args), 2):
        saved = code.top
        rk = expr(g, code, args[i])
        rv = expr(g, code, args[i + 1])
        code.abc(DSET, t, rk, rv)
        code.top = saved


def dict_set(g: Gen, code: Code, line: int, args: list[Expr], order: list[int]) -> None:
    if len(order) > 0 and order[0] == 0:  # a comprehension's: the key first
        rd = expr(g, code, args[0])
        first = expr(g, code, args[1])
        rk = expr(g, code, code.reg_local(first, args[1].ty, line))
        rv = expr(g, code, args[2])
        code.abc(DSET, rd, rk, rv)
    else:
        rv = expr(g, code, args[2])
        rd = expr(g, code, args[0])
        rk = expr(g, code, args[1])
        code.abc(DSET, rd, rk, rv)


def del_item(g: Gen, code: Code, line: int, c: Expr, k: Expr, d: int) -> None:
    match base_ty(c.ty):
        case TByteArray():
            bytes_native(g, code, line, "b.erase", [c, k], [0, 1], d)
            return
        case _:
            pass
    rd = expr(g, code, c)
    rk = expr(g, code, k)
    match base_ty(c.ty):
        case TDict():
            key_there(g, code, line, c.ty, rd, rk)
            code.abc(DDEL, rd, rk, 0)
        case TList():
            base = code.temps(2, line)
            code.abc(MOV, base, rd, 0)
            code.abc(MOV, base + 1, rk, 0)
            native(g, code, base, 2, "list.erase")
        case _:
            raise Unsupported("del of an item of this in the VM", line)


def dict_view(g: Gen, code: Code, line: int, name: str, a: Expr, d: int) -> None:
    """A dict's keys, values or items as a new list."""
    r = expr(g, code, a)
    match name.removeprefix("$"):
        case "keys" | "keys_view":
            code.abc(DKEYS, d, r, dict_kind(line, True, a.ty))
        case "values" | "values_view":
            code.abc(DVALUES, d, r, dict_kind(line, False, a.ty))
        case _:
            code.abc(DITEMS, d, r, 0)
            code.word(items_type(g, a.ty, line))


def as_float(code: Code, line: int, t: Ty, r: int) -> int:
    if kind_of(t) != KI:
        return r
    f = code.temp(line)
    code.abc(I2F, f, r, 0)
    return f


def divmod_(g: Gen, code: Code, line: int, ty: Ty, b: Builtin, args: list[Expr], d: int) -> None:
    """divmod(a, b): (a // b, a % b), each operand evaluated once."""
    ra = expr(g, code, args[0])
    rb = expr(g, code, args[1])
    base = code.temps(2, line)
    if b.of is not None and kind_of(b.of) == KF:
        fa = as_float(code, line, args[0].ty, ra)
        fb = as_float(code, line, args[1].ty, rb)
        w = code.temps(2, line)
        code.abc(MOV, w, fa, 0)
        code.abc(MOV, w + 1, fb, 0)
        native(g, code, w, 2, "divmod_f")
        code.abc(MOV, base, w, 0)
        code.abc(MODF, base + 1, fa, fb)
    else:
        code.abc(FDIVI, base, ra, rb)
        code.abc(MODI, base + 1, ra, rb)
    code.abc(NEWTUP, d, base, 2)
    code.word(tuple_type(g, ty, line))


def boxed_literal(x: Expr) -> int:
    """A literal's Any word (the VM's NaN-boxing, docs/design/microcontroller.md 9.7), or -1."""
    match x.e:
        case IntLit(n) if is_int(x.ty) and -(1 << 47) <= n < 1 << 47:
            return 0xFFFF << 48 | n & (1 << 48) - 1
        case FloatLit(_, bits) if kind_of(x.ty) == KF:
            nan = bits & 0x7FFFFFFFFFFFFFFF > 0x7FF0000000000000
            return (0x7FF8000000000000 if nan else bits) + (1 << 49) & (1 << 64) - 1
        case Leaf("bool", v) if is_bool(x.ty):
            return 6 + v
        case _:
            return -1


def scalar_or_none(t: Ty, x: Expr) -> Expr | None:
    """What DYNTO reads as a `T | None` of an int, a float, a bool or a str: the value that builtin:union would test."""
    match t, x.e:
        case TUnion(ts), Call(CBuiltin(Builtin("dynamic", "builtin:union")), args, _) if len(ts) == 2 and NONE in ts:
            if any(isinstance(u, (TInt, TFloat, TBool, TStr)) for u in ts):
                return args[0]
            return None
        case _:
            return None


def box(g: Gen, code: Code, line: int, x: Expr, d: int) -> None:
    if enum_of(g, x.ty) is None:
        w = boxed_literal(x)
        if w >= 0:
            # a literal: its Any word made here, a constant (no BOX each time it is met)
            code.abx(LOADK, d, g.image.raw_const(w))
            return
        t = base_ty(x.ty)
        if not is_boxed_type(t):
            match t:
                case TNone():
                    code.abc(LOADNIL, d, 0, 0)
                    return
                case TList() if is_tuple_list(t):
                    pass
                case TUnion() if not union_ok(g, x.ty):
                    raise Unsupported("this boxed as an Any in the VM", line)
                case TUnion(ts) if in_dynamic(g) and typed_member(g, ts):
                    r = expr(g, code, x)
                    code.abc(BOX, d, r, 2)
                    code.word(type_index(g, x.ty, line))
                    return
                case TOptional(e) if kind_of(e) != KR:
                    raise Unsupported("this boxed as an Any in the VM", line)
                case _:
                    into(g, code, x, d)
                    return
        if plain_tuple(g, x):
            into(g, code, boxed_items(g, x), d)
            return
    r = expr(g, code, x)
    # (a tuple's lists by reference: BOX's third form)
    code.abc(BOX, d, r, 2 if in_dynamic(g) and shares_lists(x.ty) else 0)
    code.word(type_index(g, x.ty, line))


def plain_tuple(g: Gen, x: Expr) -> bool:
    """(a, b) as an Any, of numbers, strs, None and such tuples: a tuple of Anys at once, not a typed one that BOX
    copies."""
    match x.e:
        case Items(xs, False, _) if isinstance(base_ty(x.ty), TTuple):
            for y in xs:
                if plain_tuple(g, y):
                    continue
                if enum_of(g, y.ty) is not None:
                    return False
                t = base_ty(y.ty)
                if not (is_int(t) or is_bool(t) or is_str(t) or t == NONE or t == ANY or kind_of(t) == KF):
                    return False
            return True
        case _:
            return False


def boxed_items(g: Gen, x: Expr) -> Expr:
    match x.e:
        case Items(xs, spread, whole) if plain_tuple(g, x):
            items = [boxed_items(g, y) for y in xs]
            anys: tuple[Ty, ...] = tuple([ANY for _ in xs])
            return Expr(Items(items, spread, whole), TTuple(anys), x.line)
        case _:
            return any_box(x)


def typed_member(g: Gen, ts: tuple[Ty, ...]) -> bool:
    """Whether a union of these holds a list as typed code keeps it, which dynamic code reads by its type."""
    for t in ts:
        if typed_items(g, t) or lists_in_tuple(t):
            return True
    return False


def shares_lists(t: Ty) -> bool:
    """Whether a tuple holds a typed list, which dynamic code changes where it is, and no typed dict, which it
    does not read."""
    match base_ty(t):
        case TTuple() | TTupleOf():
            return holds_typed(t, False) and not holds_typed(t, True)
        case _:
            return False


def holds_typed(t: Ty, dicts: bool) -> bool:
    match t:
        case TList(TAny()):
            return False
        case TList(e):
            return not dicts or holds_typed(e, dicts)
        case TDict():
            return dicts
        case TTuple(ts):
            return any(holds_typed(u, dicts) for u in ts)
        case TTupleOf(e) | TOptional(e):
            return holds_typed(e, dicts)
        case _:
            return False


# -- the runtime's functions and methods ----------------------------------------------------------------------


def takes_key(g: Gen, code: Code, x: Expr, b: Builtin, args: list[Expr], order: list[int], d: int) -> bool:
    """A built-in with key=: the native calls the function value; it compares the keys by their type."""
    line = x.line
    match b.cpp:
        case "snakehead::min_by" | "snakehead::max_by":
            # min(a, b, ..., key=f): as min([a, b, ...], key=f), the values first (C++'s order), then f
            values = Expr(ListLit(args[1:]), TList(x.ty), args[1].line)
            keyed(g, code, line, "min_by" if b.cpp == "snakehead::min_by" else "max_by", [values, args[0]], [0, 1], d)
        case "snakehead::sorted_by":
            keyed(g, code, line, "sorted_by", args, order, d)
        case "snakehead::list_min_by":
            keyed(g, code, line, "min_by", args, order, d)
        case "snakehead::list_max_by":
            keyed(g, code, line, "max_by", args, order, d)
        case "sort_by" if b.form == "method":
            keyed(g, code, line, "list.sort_by", args, order, d)
        case "snakehead::sorted_less":
            native_call(g, code, line, "sorted_less", args, order, d)
        case "snakehead::list_min_less":
            native_call(g, code, line, "min_less", args, order, d)
        case "snakehead::list_max_less":
            native_call(g, code, line, "max_less", args, order, d)
        case "sort_less" if b.form == "method":
            native_call(g, code, line, "list.sort_less", args, order, d)
        case "snakehead::free_var":
            return False
        case "snakehead::log::emit":
            log_values(g, code, line, "log.emit", 7, args, d)
        case "snakehead::log::emit_bound":
            log_values(g, code, line, "log.emit_bound", 8, args, d)
        case "snakehead::log::converted":
            log_values(g, code, line, "log.converted", 1, args, d)
        case "snakehead::log::same_function":
            native_call(g, code, line, "log.same_function", args, order, d)
        case "snakehead::log::set_deliver":
            native_call(g, code, line, "log.set_deliver", args, order, d)
        case _ if any(b.cpp.startswith(f"snakehead::{module}::") for module in NATIVE_MODULES):
            return False  # (a C library's module may call it)
        case _:
            for a in args:
                match base_ty(a.ty):
                    case TFunc():
                        raise Unsupported("a built-in taking a function (key=...) in the VM", line)
                    case _:
                        pass
            return False
    return True


def log_values(g: Gen, code: Code, line: int, name: str, fixed: int, args: list[Expr], d: int) -> None:
    """A record's values, those after the `fixed` first, each followed by its type's index."""
    base = code.temps(2 * len(args) - fixed, line)
    r = base
    for i, a in enumerate(args):
        into(g, code, a, r)
        r += 1
        if i >= fixed:
            into(g, code, int_expr(type_index(g, a.ty, a.line), a.line), r)
            r += 1
    native(g, code, base, r - base, name)
    code.move(d, base)


def keyed(g: Gen, code: Code, line: int, name: str, args: list[Expr], order: list[int], d: int) -> None:
    match base_ty(args[1].ty):
        case TFunc(_, r) if is_bool(r):
            native_call(g, code, line, name + "_i", args, order, d)
        case TFunc(_, r):
            ordered_call(g, code, line, name, r, args, order, d)
        case _:
            raise Unsupported("this key in the VM", line)


def runtime(g: Gen, code: Code, x: Expr, b: Builtin, args: list[Expr], order: list[int], d: int) -> None:
    if takes_key(g, code, x, b, args, order, d):
        return
    if b.form == "method":
        method(g, code, x, b, args, order, d)
    else:
        function(g, code, x, b.cpp, args, order, d)


def flagged(g: Gen, code: Code, xs: list[Expr], base: int) -> int:
    """Optional ints into registers from base: which are omitted (None), bit i for the i-th."""
    flags = 0
    for i, x in enumerate(xs):
        if is_none_lit(x):
            flags |= 1 << i
            code.abx(LOADI, base + i, BIAS)
        else:
            into(g, code, x, base + i)
    return flags


def slice3(g: Gen, code: Code, line: int, args: list[Expr], d: int) -> None:
    """xs[lo:hi:step]: an omitted bound (None) flagged."""
    base = code.temps(5, line)
    into(g, code, args[0], base)
    flags = flagged(g, code, args[1:3], base + 1)
    into(g, code, args[3], base + 3)
    code.abx(LOADI, base + 4, flags + BIAS)
    native(g, code, base, 5, "slice3")
    code.move(d, base)


def slice_store(g: Gen, code: Code, line: int, name: str, args: list[Expr], d: int) -> None:
    """xs[lo:hi(:step)] = ys (ys first, as CPython evaluates it) and del xs[lo:hi(:step)]."""
    store = name == "set_slice"
    bounds = args[1:-1] if store else args[1:]
    base = code.temps(6, line)
    if store:
        into(g, code, args[-1], base + 4)
    else:
        code.abc(LOADNIL, base + 4, 0, 0)
    into(g, code, args[0], base)
    flags = flagged(g, code, bounds[:2], base + 1)
    if len(bounds) == 3:
        into(g, code, bounds[2], base + 3)
    else:
        code.abx(LOADI, base + 3, 1 + BIAS)
    code.abx(LOADI, base + 5, flags + BIAS)
    native(g, code, base, 6, "list." + name)
    code.move(d, base)


def str_find_at(g: Gen, code: Code, line: int, name: str, args: list[Expr], d: int) -> None:
    """s.find(x, start[, end]): an omitted or None bound flagged (bit 0 start, bit 1 end)."""
    base = code.temps(5, line)
    into(g, code, args[0], base)
    into(g, code, args[1], base + 1)
    bounds = args[2:4]
    for x in bounds:
        if not is_none_lit(x) and not is_int(x.ty):
            raise Unsupported("an optional bound of a str's method in the VM", line)
    flags = flagged(g, code, bounds, base + 2)
    if len(bounds) == 1:
        flags |= 2
        code.abx(LOADI, base + 3, BIAS)
    code.abx(LOADI, base + 4, flags + BIAS)
    native(g, code, base, 5, f"str.{name}_at")
    code.move(d, base)


def lfind(g: Gen, code: Code, line: int, mode: int, args: list[Expr], order: list[int], d: int) -> None:
    """xs.index(x), xs.count(x), xs.remove(x) (mode 0, 1, 2), the elements compared by their type's ==."""
    base = window(g, code, line, args, order)
    elt = elt_of(line, args[0].ty)
    code.abc(LFIND, d, base + 1, base)
    code.word(type_index(g, elt, line) | mode << 30)


def with_int(g: Gen, code: Code, x: Expr, name: str, args: list[Expr], n: int, order: list[int], d: int) -> None:
    """A native given one more argument, the int n, after the others."""
    line = x.line
    native_call(g, code, line, name, args + [int_expr(n, args[-1].line)], full_order(len(args), order) + [len(args)], d)


def method(g: Gen, code: Code, x: Expr, b: Builtin, args: list[Expr], order: list[int], d: int) -> None:
    line = x.line
    name = b.cpp
    recv = args[0].ty
    n = len(args)
    match base_ty(recv):
        case TBytes() | TByteArray():
            bytes_method(g, code, line, name, args, order, d)
        case TDictView() if name == "list":
            native_call(g, code, line, "list.copy", args, order, d)
        case TStr():
            str_method(g, code, x, name, args, order, d)
        case TList(e) if name == "sort":
            ordered_call(g, code, line, "list.sort", e, args, order, d)
        case TList() | TTupleOf() if name == "slice" and n == 4:
            slice3(g, code, line, args, d)
        case TList() if name == "set_slice" or name == "erase_slice":
            slice_store(g, code, line, name, args, d)
        case TList() | TTupleOf() if name == "slice" and n == 3:
            rl = expr(g, code, args[0])
            base = code.temps(2, line)
            into(g, code, args[1], base)
            into(g, code, args[2], base + 1)
            code.abc(LSLICE, d, rl, base)
        case TList() if name == "list" and made_by_view(args[0]):
            into(g, code, args[0], d)
        case TList() | TTupleOf() if n == 2 and name in ("index", "count", "remove"):
            lfind(g, code, line, 0 if name == "index" else 1 if name == "count" else 2, args, order, d)
        case TList():
            known_native(g, code, line, "list." + name, args, order, d)
        case TDict(_, v):
            dict_method(g, code, x, name, v, args, order, d)
        case _:
            raise Unsupported(f"the method {name} of this in the VM", line)


def made_by_view(x: Expr) -> bool:
    match x.e:
        case Call(CBuiltin(Builtin("dict_view"))):
            return True
        case _:
            return False


def known_native(g: Gen, code: Code, line: int, name: str, args: list[Expr], order: list[int], d: int) -> None:
    if name not in KNOWN and not name.startswith("sys:"):
        raise Unsupported(f"the built-in {name} in the VM", line)
    native_call(g, code, line, name, args, order, d)


def str_method(g: Gen, code: Code, x: Expr, name: str, args: list[Expr], order: list[int], d: int) -> None:
    line = x.line
    n = len(args)
    if name == "slice" and n == 4:
        slice3(g, code, line, args, d)
    elif n > 2 and name in ("find", "rfind", "count", "startswith", "endswith", "index", "rindex"):
        str_find_at(g, code, line, name, args, d)
    elif n == 2 and name in ("partition", "rpartition"):
        with_int(g, code, x, "str." + name, args, type_index(g, x.ty, line), order, d)
    elif n == 2 and name in ("startswith_any", "endswith_any"):
        match base_ty(args[1].ty):
            case TTuple(ts):
                with_int(g, code, x, "str." + name, args, len(ts), order, d)
            case _:
                raise Unsupported(f"{name} of this in the VM", line)
    else:
        known_native(g, code, line, "str." + (name[:-1] if len(name) > 1 and name.endswith("_") else name), args, order, d)


def dict_method(g: Gen, code: Code, x: Expr, name: str, v: Ty, args: list[Expr], order: list[int], d: int) -> None:
    line = x.line
    # an int | None (an Any word), a tuple | None (a tuple of Anys)
    boxed = union_boxes(v) and base_ty(x.ty) != base_ty(v)
    match name:
        case "get" | "get_or_none":
            if len(args) == 2 and boxed:
                typed_call(g, code, line, "dict.get_t", v, args, order, d)
            else:
                native_call(g, code, line, "dict.get", args, order, d)
        case "pop_or_none":
            if boxed:
                typed_call(g, code, line, "dict.pop_t", v, args, order, d)
            else:
                native_call(g, code, line, "dict.pop_none", args, order, d)
        case "keys" | "keys_view" | "values" | "values_view" | "items" | "items_view" if live_view(x.ty):
            native_call(g, code, line, "view.new", args, order, d)
        case "keys" | "keys_view" | "values" | "values_view" | "items" | "items_view":
            dict_view(g, code, line, name, args[0], d)
        case "popitem":
            base = code.temps(2, line)
            into(g, code, args[0], base)
            code.abx(LOADI, base + 1, type_index(g, x.ty, line) + BIAS)
            native(g, code, base, 2, "dict.popitem")
            code.move(d, base)
        case "pop" if len(args) == 2:
            base = window(g, code, line, args, order)
            key_there(g, code, line, args[0].ty, base, base + 1)
            native(g, code, base, 2, "dict.pop")
            code.move(d, base)
        case _:
            known_native(g, code, line, "dict." + name, args, order, d)


def math_native(name: str, args: list[Expr]) -> bool:
    sig = MATH.get(name, "")
    if len(sig) != len(args) or len(sig) == 0:
        return False
    for i, a in enumerate(args):
        if sig[i] == "f" and kind_of(a.ty) != KF:
            return False
        if sig[i] == "i" and not is_int(a.ty):
            return False
    return True


def extremes(g: Gen, code: Code, line: int, ty: Ty, least: bool, args: list[Expr], order: list[int], d: int) -> None:
    """min(a, b, c, ...): its arguments, then folded pairwise, left to right (the first extreme wins)."""
    name = ("min2" if least else "max2") + suffix(line, ty)
    typed = name.endswith("_t")
    n = len(args)
    base = code.temps(n, line)
    for i in full_order(n, order):
        into(g, code, args[i], base + i)
    w = code.temps(3, line)
    code.abc(MOV, w, base, 0)
    for i in range(1, n):
        code.abc(MOV, w + 1, base + i, 0)
        if typed:
            code.abx(LOADI, w + 2, type_index(g, ty, line) + BIAS)
        native(g, code, w, 3 if typed else 2, name)
    code.move(d, w)


def function(g: Gen, code: Code, x: Expr, name: str, args: list[Expr], order: list[int], d: int) -> None:
    line = x.line
    n = len(args)
    if name.startswith("snakehead::exception_") and own_text(g, x):
        native_call(g, code, line, "exc.own_str" if "exception_str" in name else "exc.own_repr", args, order, d)
        return
    known = CALLS.get(name)
    if known is not None:
        native_call(g, code, line, known, args, order, d)
        return
    for module in NATIVE_MODULES:   # (its natives are in a shvm built with it)
        if name.startswith(f"snakehead::{module}::"):
            native_call(g, code, line, module + ":" + name[len(module) + 13:], args, order, d)
            return
    match name:
        case "snakehead::id_of" if n == 1 and kind_of(args[0].ty) == KR:
            native_call(g, code, line, "id", args, order, d)
        case "snakehead::Int" | "snakehead::int_text":  # (the VM makes each piece of a print's text in its turn)
            into(g, code, args[0], d)
        case "snakehead::threading::claim" | "snakehead::threading::claim_now":  # (the VM runs one thread)
            code.abc(LOADB, d, 1, 0)
        case "snakehead::threading::unclaim" | "snakehead::threading::unclaim_now":
            pass
        case "snakehead::abs_int":
            one(g, code, ABSI, args[0], d)
        case "snakehead::type_attr_name":
            type_name(g, code, line, args, order, d)
        case "snakehead::iter_view":
            walked = dict_walked(args[0])
            if walked is None:
                # a dict view (a list of its keys, values or items) walked
                t = item_of(g, x.ty)
                link = request_iter(g, line, "iter", [TList(t)], [False], t)
                base = window(g, code, line, args, order)
                code.abc(CALL, base, 1, 0)
                code.word(g.image.funcrefs.intern(link))
                code.move(d, base)
                return
            dict_iterator(g, code, line, "dictiter", walked[0], walked[1], item_of(g, x.ty), d)
        case "snakehead::exception_str":
            one(g, code, EXCSTR, args[0], d)
        case "snakehead::py_contains":
            compare(g, code, line, "in", args[1], args[0], d)
        case "snakehead::py_index":
            lfind(g, code, line, 0, args, order, d)
        case "snakehead::py_count":
            lfind(g, code, line, 1, args, order, d)
        case "snakehead::py_remove":
            lfind(g, code, line, 2, args, order, d)
        case "snakehead::any_is" | "snakehead::same_object":
            ra = expr(g, code, args[0])
            rb = expr(g, code, args[1])
            code.abc(IS, d, ra, rb)
        case "snakehead::truediv_u64" | "snakehead::truediv_u64_int" | "snakehead::truediv_int_u64":
            ra = expr(g, code, args[0])
            rb = expr(g, code, args[1])
            code.abc(DIVI, d, ra, rb)
        case "snakehead::free_var":
            base = code.temps(3, line)
            into(g, code, args[1], base)
            into(g, code, args[2], base + 1)
            if n > 3:
                into(g, code, args[3], base + 2)
            else:
                code.abc(LOADB, base + 2, 0, 0)
            native(g, code, base, 3, "free_var")
            into(g, code, args[0], d)
        case "snakehead::module_var":
            base = code.temps(3, line)
            for i in range(3):
                into(g, code, args[i + 1], base + i)
            native(g, code, base, 3, "module_var")
            into(g, code, args[0], d)
        case "snakehead::unreachable":
            pass
        case "snakehead::sum" | "snakehead::sum_list" | "snakehead::list_sum" | "snakehead::list_fsum":
            ordered_call(g, code, line, "sum", list_item(args[0].ty), args, order, d)
        case "snakehead::min" | "snakehead::list_min" if n == 1:
            ordered_call(g, code, line, "min", list_item(args[0].ty), args, order, d)
        case "snakehead::max" | "snakehead::list_max" if n == 1:
            ordered_call(g, code, line, "max", list_item(args[0].ty), args, order, d)
        case "snakehead::min" if n == 2:
            ordered_call(g, code, line, "min2", x.ty, args, order, d)
        case "snakehead::max" if n == 2:
            ordered_call(g, code, line, "max2", x.ty, args, order, d)
        case "snakehead::list_min_or" if n == 2:
            ordered_call(g, code, line, "min_or", list_item(args[0].ty), args, order, d)
        case "snakehead::list_max_or" if n == 2:
            ordered_call(g, code, line, "max_or", list_item(args[0].ty), args, order, d)
        case "snakehead::min_of" | "snakehead::max_of" if n >= 2:
            extremes(g, code, line, x.ty, name == "snakehead::min_of", args, order, d)
        case "snakehead::hash_u64":
            hash_of(g, code, line, args[0], INT, d)
        case "snakehead::contains_u64":
            compare(g, code, line, "in", args[1], args[0], d)
        case "snakehead::delitem_u64":
            inner = Builtin("del_item", "", None, "form", "", True, True)
            builtin(g, code, x, inner, args, order, d)
        case "snakehead::frozenset_isdisjoint":
            as_method(g, code, x, "isdisjoint", args, order, d)
        case "enum_invert_" | "enum_value_members_" if n == 1:
            flag_function(g, code, line, name, args[0], d)
        case "enum_name_or_none_":
            typed_call(g, code, line, "flag.name_t", args[0].ty, args, order, d)
        case "snakehead::tuple_index" if n == 2:
            # t[i] of a tuple of one item type, i known when it runs: its length a third argument
            match base_ty(args[0].ty):
                case TTuple(ts):
                    with_int(g, code, x, "tuple.at", args, len(ts), order, d)
                case _:
                    raise Unsupported("this tuple's index in the VM", line)
        case "snakehead::str_maketrans" if is_str(args[0].ty):
            native_call(g, code, line, "str.maketrans", args, order, d)
        case "snakehead::str_maketrans" if n == 1:
            # maketrans(d): the result's values kept as d's are (its list kind)
            match base_ty(args[0].ty):
                case TDict(_, v):
                    values = int_expr(list_kind(v), args[0].line)
                    native_call(g, code, line, "str.maketrans_d", [args[0], values], [0, 1], d)
                case _:
                    raise Unsupported("maketrans of this in the VM", line)
        case "snakehead::str_translate" if n == 2:
            how = 2
            match base_ty(args[1].ty):
                case TDict(_, v):
                    how = 1 if is_str(v) else 0 if is_int(v) else 2
                case _:
                    pass
            native_call(g, code, line, "str.translate", args + [int_expr(how, args[0].line)], full_order(2, order) + [2], d)
        case "snakehead::overload_not_none":
            # its object where the implementation's result may be None: narrowed (None a TypeError)
            inner = Builtin("narrow", "", x.ty, "form", "", True, False)
            builtin(g, code, x, inner, [args[0]], [0], d)
        case "as_tuple_":
            as_tuple(g, code, line, x.ty, args[0], d)
        case "snakehead::sorted" | "snakehead::sorted_list":
            ordered_call(g, code, line, "sorted", list_item(args[0].ty), args, order, d)
        case _:
            if name.startswith("snakehead::array_"):
                # an array's operation: its native, a constructor's typecode first
                op, _, rest = name[17:].partition("<")
                if rest == "":
                    bytes_native(g, code, line, "arr." + op, args, order, d)
                else:
                    typecode = int_expr(ord(rest[rest.index("'") + 1]), line)
                    bytes_native(g, code, line, "arr." + op, [typecode] + args, [], d)
            elif name.startswith("snakehead::math::") and math_native(name[17:], args):
                native_call(g, code, line, "math." + name[17:], args, order, d)
            elif name.startswith("snakehead::re::"):
                native_call(g, code, line, "re." + name[15:], args, order, d)
            elif name.startswith("snakehead::min_of<"):
                ordered_call(g, code, line, "min2", x.ty, args, order, d)
            elif name.startswith("snakehead::max_of<"):
                ordered_call(g, code, line, "max2", x.ty, args, order, d)
            elif name.startswith("std::get<") and is_tuple(args[0].ty):
                r = expr(g, code, args[0])
                code.abc(TGET, d, r, int(name[9:-1]))
            elif name.startswith("snakehead::exception_with<"):
                match base_ty(x.ty):
                    case TClass(c):
                        construct(g, code, line, g.program.classes[c], 0, args, order, d)
                    case _:
                        raise Unsupported("this exception in the VM", line)
            elif name.startswith("snakehead::overload_member<") and union_ok(g, args[0].ty):
                # an overloaded function's result (its union) as the overload chosen gives it
                union_member(g, code, line, args[0], x.ty, d)
            elif name.startswith("snakehead::unicode_error_"):
                known_native(g, code, line, "ue." + name[25:], args, order, d)
            elif name.startswith("snakehead::os_error_"):
                known_native(g, code, line, "ose." + name[20:], args, order, d)
            elif name.startswith("snakehead::ffi::Destructor{&ffi_fn_snakehead_system_"):
                known_native(g, code, line, "sys:$gc_" + name[len("snakehead::ffi::Destructor{&ffi_fn_snakehead_system_"):name.index("}") - 1], args, order, d)
            elif name.startswith("snakehead::bytes::") or name.startswith("snakehead::bytearray::"):
                known_native(g, code, line, name[11:].replace("::", "."), args, order, d)
            elif name.startswith("snakehead::") and name.endswith("_u64") and name[11:-4] in U64_METHODS:
                as_method(g, code, x, name[11:-4], args, order, d)
            elif name.startswith("snakehead::ffi::") or name.startswith("snakehead_ffi"):
                raise NotPorted("hosts")
            else:
                raise Unsupported(f"the runtime function {name} in the VM", line)


# A u64 in a container's operations: an int, compared by its value
U64_METHODS = ["remove", "index", "count", "get", "pop", "discard"]


def as_method(g: Gen, code: Code, x: Expr, name: str, args: list[Expr], order: list[int], d: int) -> None:
    builtin(g, code, x, Builtin("runtime", "", None, "method", name, True, False), args, order, d)


def as_tuple(g: Gen, code: Code, line: int, ty: Ty, x: Expr, d: int) -> None:
    """A NamedTuple's fields as a tuple."""
    match x.ty:
        case TClass(i):
            c = g.program.classes[i]
            r = expr(g, code, x)
            fields = generic_of(c).fields
            base = code.temps(max(len(fields), 1), line)
            for k, f in enumerate(fields):
                code.abc(GETF, base + k, r, field_index(line, c, f.name))
            code.abc(NEWTUP, d, base, len(fields))
            code.word(tuple_type(g, ty, line))
        case _:
            raise Unsupported("as_tuple_ of this in the VM", line)


def own_text(g: Gen, x: Expr) -> bool:
    """Whether the text of the exception may be made by a __str__ or __repr__ of the program."""
    g.texts.note_program()
    return len(g.texts.of(x)) > 0


def is_tuple(t: Ty) -> bool:
    match base_ty(t):
        case TTuple():
            return True
        case _:
            return False
