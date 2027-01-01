# SPDX-License-Identifier: MIT
"""The code of the expressions (vmgen.ml, "expressions"): expr() gives the register an expression's value
is in, into() puts it in a given one. What is not ported raises NotPorted."""

from __future__ import annotations

from base.not_ported import NotPorted
from hir.hir import (
    Arith,
    BoolOp,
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
    ConstRef,
    CSuper,
    Expr,
    Field,
    FloatLit,
    Format,
    Func,
    FuncRef,
    GenericRef,
    IfExp,
    Index,
    IntLit,
    Items,
    Leaf,
    ListLit,
    Local,
    Meth,
    NarrowedAs,
    Neg,
    Not,
    NotNone,
    Operator,
    StrLit,
    TAny,
    TArray,
    TBool,
    TByteArray,
    TBytes,
    TClass,
    TDict,
    TDictView,
    Test,
    TFloat,
    TInt,
    TList,
    TNone,
    ToFloat,
    TOptional,
    TPlain,
    TStr,
    TTuple,
    TTupleOf,
    TType,
    TUnion,
    TVar,
    Ty,
    UnionCast,
    UnionGet,
    Var,
    Widen,
    field_may_be_unset,
    find_method,
    generic_of,
    is_default_text,
    is_exception_class,
)
from vm.image import Unsupported
from vm.vm_code import BIAS, Code
from vm.vm_layout import (
    all_fields,
    class_of,
    dc_link,
    family_tracked,
    field_index,
    instance_above,
    link_on,
    meth_link,
    mlink,
    ordered_by_fields,
    own_init,
    refuse_hosts,
    vslot,
)
from vm.vm_ops import (
    ADDF,
    ADDI,
    ANYIS,
    BAND,
    BIND,
    BINDV,
    BOR,
    BOX,
    BXOR,
    CALL,
    CALLF,
    CALLM,
    CALLN,
    CALLV,
    CMPIF,
    CONCAT,
    DGET,
    DIN,
    DIVF,
    DIVI,
    EQF,
    EQI,
    EQS,
    EQT,
    FDIVF,
    FDIVI,
    FIXED,
    FUNC,
    GETF,
    GETFC,
    GETG,
    I2F,
    IS,
    ISINST,
    JF,
    JFEQF,
    JFEQI,
    JMP,
    JOIN,
    JT,
    LAPPEND,
    LAPPENDB,
    LAPPENDF,
    LAPPENDI,
    LAPPENDR,
    LAPPENDV,
    LGET,
    LGETB,
    LGETF,
    LGETI,
    LGETR,
    LGETV,
    LIN,
    LOADB,
    LOADI,
    LOADK,
    LOADNIL,
    LSET,
    LSETB,
    LSETF,
    LSETI,
    LSETR,
    LSETV,
    MODF,
    MODI,
    MOV,
    MULF,
    MULI,
    NEGF,
    NEGI,
    NEW,
    NEWEXC,
    NEWLIST,
    NEWTUP,
    NOT,
    NOTNONE,
    ORD,
    PARSEI,
    POWF,
    POWI,
    SETF,
    SGET,
    SHL,
    SHR,
    SIN,
    STRMUL,
    SUBF,
    SUBI,
    TGET,
    TOSTR,
    TRUTH,
    UNBOX,
)
from vm.vm_types import (
    ANY,
    BOOL,
    BOUND,
    INT,
    INT_MAX,
    INT_MIN,
    KF,
    KI,
    KR,
    STR,
    Gen,
    base_ty,
    classref,
    dict_typed,
    elt_of,
    enum_of,
    fixed_width,
    generic_class,
    global_index,
    inst,
    is_adict,
    is_bool,
    is_flag,
    is_int,
    is_set,
    is_str,
    kind_of,
    list_kind,
    member_kind,
    narrow_kind,
    py_name,
    request_closure,
    request_func,
    request_meth,
    resolve,
    storage_kind,
    tuple_type,
    type_index,
    typed_inside,
    union_ok,
)

MAX_DISPLAY = 64  # the items of a display put in registers at once; a longer one is filled item by item

# A list's get, set and append for each kind its elements have (list_kind)
LGETS = [LGET, LGETI, LGETF, LGETB, LGETR]
LSETS = [LSET, LSETI, LSETF, LSETB, LSETR]
LAPPENDS = [LAPPEND, LAPPENDI, LAPPENDF, LAPPENDB, LAPPENDR]


def list_abc(code: Code, op: int, t: Ty, a: int, b: int, c: int) -> None:
    """A list's instruction, for one of fixed-width items with the word that says their kind."""
    code.abc(op, a, b, c)
    kind = narrow_kind(t)
    if kind != 0:
        code.word(kind)


def lget(code: Code, t: Ty, a: int, b: int, c: int) -> None:
    list_abc(code, LGETV if narrow_kind(t) != 0 else LGETS[list_kind(t)], t, a, b, c)


def lset(code: Code, t: Ty, a: int, b: int, c: int) -> None:
    list_abc(code, LSETV if narrow_kind(t) != 0 else LSETS[list_kind(t)], t, a, b, c)


def lappend(code: Code, t: Ty, a: int, b: int) -> None:
    list_abc(code, LAPPENDV if narrow_kind(t) != 0 else LAPPENDS[list_kind(t)], t, a, b, 0)


# What the C++ names of the wrappers of stdlib/'s own C functions start with (Ffi.wrapper_cpp)
SYSTEM_WRAPPER = "ffi_fn_snakehead_system_"


def native(g: Gen, code: Code, base: int, n: int, name: str) -> None:
    """The native `name` called on the n registers from base, its result in base."""
    code.abx(CALLN, base, n)
    code.word(g.image.natives.intern(name))


def runtime_call(name: str, ty: Ty, line: int, args: list[Expr]) -> Expr:
    """A call of a runtime function (Builtin_facts.call_rt)."""
    b = Builtin("runtime", "", None, "function", name, True, False)
    return Expr(Call(CBuiltin(b), args, list(range(len(args)))), ty, line)


def int_expr(n: int, line: int) -> Expr:
    return Expr(IntLit(n), INT, line)


def str_expr(s: str, line: int) -> Expr:
    data = s.encode("utf-8")
    return Expr(StrLit(len(data), data, False), STR, line)


def full_order(n: int, order: list[int]) -> list[int]:
    """The order a call's n arguments are evaluated in: as written, then the defaults it leaves out."""
    out = [i for i in order if i < n]
    if len(out) < n:
        for i in range(n):
            if i not in order:
                out.append(i)
    return out


def is_dynamic_module(g: Gen, name: str) -> bool:
    return any(m.name == name and m.dynamic for m in g.program.modules)


def unbound_check(g: Gen, x: Expr, v: Var) -> Expr | None:
    """A read of a module variable the top may leave unassigned, outside the top: its flag tested, CPython's
    NameError, or another module's AttributeError. (The read inside is on line -1: checked by no other.)"""
    if (v.id, x.line, x.col) in g.unbound:
        how = "builtin:defined" if v.is_global else "builtin:free" if g.unbound[(v.id, x.line, x.col)] else "builtin:bound"
        return vm_dyn.dyn(how, ANY, x.line, [Expr(x.e, x.ty, -1), str_expr(v.name, x.line)])
    if not v.maybe_unbound or not v.is_global or x.line < 0 or (g.in_init and v.module == g.here_mod):
        return None
    flag = v.flag
    if flag is None:
        raise NotPorted("a variable's flag")
    test = Expr(Local(flag), BOOL, x.line)
    read = Expr(x.e, x.ty, -1)
    name = str_expr(v.name, x.line)
    if v.module == g.here_mod:
        return runtime_call("snakehead::free_var", x.ty, x.line, [read, test, name, Expr(Leaf("bool", 1), BOOL, x.line)])
    shown = v.module
    for m in g.program.modules:
        if m.name == v.module and m.python_name != "":
            shown = m.python_name
    return runtime_call("snakehead::module_var", x.ty, x.line, [read, test, name, str_expr(shown, x.line)])


def expr(g: Gen, code: Code, x: Expr) -> int:
    match x.e:
        case Local(v):
            if not v.is_global and not v.boxed and (len(g.unbound) == 0 or (v.id, x.line, x.col) not in g.unbound):
                return code.reg_of(v, x.line)
        case Leaf("self"):
            return code.self_reg
        case _:
            pass
    t = code.temp(x.line)
    code.fresh = t
    into(g, code, x, t)
    return t


def chain_operand(g: Gen, code: Code, fresh: bool, a: Expr, d: int) -> int:
    """The left operand of an operator whose value goes to register d: in a chain, a + b + c + ..., the chain
    before it, made in d too where nothing is in d yet, so that one of any length needs one register."""
    if fresh and isinstance(a.e, Arith):
        code.fresh = d
        into(g, code, a, d)
        return d
    return expr(g, code, a)


def quiet(g: Gen, code: Code, x: Expr, d: int) -> bool:
    match x.e:
        case IntLit(n):
            return INT_MIN <= n <= INT_MAX
        case FloatLit():
            return True
        case StrLit(_, _, is_bytes):
            return not is_bytes
        case Leaf(kind):
            return kind == "bool" or kind == "none"
        case Local(v):
            return not v.is_global and not v.boxed and code.vars.get(v.id) != d and (v.id, x.line, x.col) not in g.unbound
        case Not(a):
            return quiet(g, code, a, d)
        case Test("is_none", a):
            return quiet(g, code, a, d)
        case BoolOp(xs):
            return all(quiet(g, code, y, d) for y in xs)
        case Compare("eq" | "ne" | "lt" | "le" | "gt" | "ge", a, b):
            return is_plain(a.ty) and is_plain(b.ty) and quiet(g, code, a, d) and quiet(g, code, b, d)
        case _:
            return False


def is_plain(t: Ty) -> bool:
    match base_ty(t):
        case TInt() | TFloat() | TBool() | TStr():
            return True
        case _:
            return False


def keeps(g: Gen, code: Code, d: int, xs: list[Expr]) -> bool:
    """Whether register d may hold a part's value while xs, the parts after it, are evaluated: not a variable's
    register that one of them reads (p = q and p), or that keeps its value where one raises."""
    return d not in code.var_regs or all(quiet(g, code, x, d) for x in xs)


def load_int(g: Gen, code: Code, n: int, d: int) -> None:
    if -BIAS <= n < BIAS:
        code.abx(LOADI, d, n + BIAS)
    else:
        code.abx(LOADK, d, g.image.int_const(n))


def load_str(g: Gen, code: Code, s: bytes, d: int) -> None:
    code.abx(LOADK, d, g.image.str_const(s))


def is_u64(t: Ty) -> bool:
    return fixed_width(t) == 7


def may_fail(g: Gen, x: Expr) -> bool:
    """Whether an expression's own operation, no call, may raise: a traceback names its line."""
    match x.e:
        case Index() | NotNone() | ToFloat():
            return True
        case Arith(op, _, _):
            return op in ("div", "floordiv", "mod", "pow", "lshift", "rshift")
        case Field(_, _, c):
            return family_tracked(g, c)
        case _:
            return False


def into(g: Gen, code: Code, x: Expr, d: int) -> None:
    """An expression's value into register d."""
    line = x.line
    fresh = code.fresh == d
    code.fresh = -1
    saved = code.top
    # an operation that may fail on a later line of its statement: on its own line, as a call is (below)
    started = code.line
    later = line > started and started > 0 and may_fail(g, x)
    if later:
        code.at_line(line)
    match x.e:
        case IntLit(n):
            if n < INT_MIN or n > INT_MAX:
                # past 64 bits: its decimal text in the constant pool, parsed as int() parses it
                t = code.temp(line)
                load_str(g, code, str(n).encode("utf-8"), t)
                code.abc(PARSEI, d, t, 0)
            elif n < 0 and is_u64(x.ty):
                # a u64 above 2**63 - 1 (its bits as an int64 here): the int it is
                t = code.temp(line)
                load_str(g, code, str(n + (1 << 64)).encode("utf-8"), t)
                code.abc(PARSEI, d, t, 0)
            else:
                load_int(g, code, n, d)
        case FloatLit(_, bits):
            code.abx(LOADK, d, g.image.float_const(bits))
        case StrLit(_, data, False):
            load_str(g, code, data, d)
        case StrLit(_, data, _):
            code.abx(LOADK, d, g.image.bytes_const(data))
        case Leaf() as lf:
            leaf(g, code, lf, line, d)
        case Local(v):
            local(g, code, x, v, d)
        case ConstRef(k):
            if k.runtime == "sys_argv":
                native(g, code, d, 0, "sys.argv")
            elif k.runtime != "":
                raise NotPorted("hosts")
            else:
                into(g, code, k.value, d)
        case FuncRef(f):
            if f.host:
                raise Unsupported("a host function as a value in the VM", line)
            code.abc(FUNC, d, 1, 0)  # (1, 0: its one object)
            code.word(g.image.funcrefs.intern(func_link(g, f)))
        case CallValue(called, args, order):
            base = code.temps(1 + len(args), line)
            into(g, code, called, base)
            for i in full_order(len(args), order):
                into(g, code, args[i], base + 1 + i)
            code.abc(CALLF, base, len(args), 0)
            code.move(d, base)
        case NotNone(a, use, name):
            not_none(g, code, x, a, use, name, d)
        case Test() as tst:
            test(g, code, x, tst, d)
        case UnionCast(a):
            if union_ok(g, a.ty) and not union_ok(g, x.ty):
                union_member(g, code, line, a, x.ty, d)
            else:
                into(g, code, a, d)
        case Widen(a):
            into(g, code, a, d)
        case UnionGet(a, i):
            match a.ty:
                case TUnion(ts) if union_ok(g, a.ty):
                    union_member(g, code, line, a, ts[i], d)
                case _:
                    raise Unsupported("a union's member read in the VM", line)
        case Arith(op, a, b):
            arith(g, code, fresh, line, x.ty, op, a, b, d)
        case Neg(a):
            w = fixed_width(x.ty)
            if w >= 0:
                fixed_call(g, code, line, w, 10, a, None, d)
            else:
                r = expr(g, code, a)
                code.abc(NEGF if kind_of(x.ty) == KF else NEGI, d, r, 0)
        case Not(a):
            r = cond(g, code, a)
            code.abc(NOT, d, r, 0)
        case ToFloat(a):
            r = expr(g, code, a)
            code.abc(I2F, d, r, 0)
        case Compare("lt" | "le" | "gt" | "ge" as op, a, b) if (asked := by_methods(g, a.ty)) is not None:
            order_objects(g, code, line, asked, op, a, b, d)
        case Compare(op, a, b):
            compare(g, code, line, op, a, b, d)
        case Chain(xs, ops):
            chain(g, code, x, xs, ops, d)
        case BoolOp(xs, is_and):
            bool_op(g, code, line, xs, is_and, d)
        case IfExp(c, a, b):
            jf = jump_unless(g, code, c)
            into(g, code, a, d)
            j = code.jump(JMP, 0)
            code.patch(jf, code.here())
            into(g, code, b, d)
            code.patch(j, code.here())
        case Index(a, key):
            index(g, code, line, a, key, d)
        case ListLit(xs):
            list_display(g, code, line, x.ty, xs, d)
        case Items(xs, False, _):
            base = code.temps(len(xs), line)
            for i, y in enumerate(xs):
                into(g, code, y, base + i)
            code.abc(NEWTUP, d, base, len(xs))
            code.word(tuple_type(g, x.ty, line))
        case Items(xs, _, spread):
            pack(g, code, line, elt_of(line, x.ty), xs, spread, d)
        case Format() as fmt:
            format_(g, code, line, fmt, d)
        case Comp(body, result) if isinstance(x.ty, TNone) and not isinstance(result.ty, TNone):
            # (a print() or a log call with statements before it: its local, of any type, is no value of it)
            vm_stmt.stmts(g, code, body)
            code.abc(LOADNIL, d, 0, 0)
        case Comp(body, result):
            vm_stmt.stmts(g, code, body)
            code.move(d, code.reg_of(result, line))
        case Call(callee, args, order):
            # a call on a later line of its statement: on its own line while it runs, as CPython's
            # traceback reports it; the statement's line again after it
            was = code.line
            if line > was and was > 0:
                code.at_line(line)
            call(g, code, x, callee, args, order, d)
            if code.line != was and was > 0:
                code.at_line(was)
        case Field(o, read, owner):
            read_field(g, code, line, o, read.name, owner, d)
        case BoundMethod(on, bound):
            m = bound
            o = on
            if generic_of(m.cls).kind == "protocol":
                stands = receiver_class(g, on)
                if stands is None:
                    raise Unsupported("a method of a Protocol's value bound as a value in the VM", line)
                found = find_method(stands, m.name)
                if found is not None:
                    m = found
                o = Expr(on.e, TClass(stands.index), on.line, on.col)
            r = expr(g, code, o)
            if m.host:
                raise NotPorted("hosts")
            if m.is_virtual:
                code.abc(BINDV, d, r, 0)
                code.word(vslot(line, m))
            else:
                code.abc(BIND, d, r, 0)
                code.word(g.image.funcrefs.intern(link_on(g, o, m)))
        case Closure(made):
            closure(g, code, line, made, d)
        case GenericRef(named, targs):
            if named.host or len(named.captures) > 0:
                raise Unsupported("this generic function as a value in the VM", line)
            link = request_func(g, line, named, [resolve(g, u) for u in targs], func_link(g, named))
            code.abc(FUNC, d, 1, 0)
            code.word(g.image.funcrefs.intern(link))
        case NarrowedAs(a, held, attribute, use, name):
            narrowed_as(g, code, line, a, held, attribute, use, name, d)
        case Operator(m, a, b):
            call(g, code, x, CMethod(m), [a, b], [], d)
    if later:
        code.at_line(started)
    code.top = saved


def leaf(g: Gen, code: Code, x: Leaf, line: int, d: int) -> None:
    match x.kind:
        case "bool":
            code.abc(LOADB, d, x.number, 0)
        case "none":
            code.abc(LOADNIL, d, 0, 0)
        case "self":
            code.move(d, code.self_reg)
        case "enum_member":
            e = g.program.enums[x.number]
            if is_flag(e):
                # a Flag's member: its value (its bits), not its position
                value = e.members[x.member][1]
                if isinstance(value, str):
                    raise Unsupported("a Flag of str values in the VM", line)
                code.abx(LOADK, d, g.image.int_const(value))
            else:
                code.abx(LOADI, d, x.member + BIAS)
        case "type_ref" if x.of is not None:
            vm_dyn.type_ref(g, code, line, vm_dyn.seen_type(x.of), d)
        case _:
            raise Unsupported("this value in the VM", line)


def local(g: Gen, code: Code, x: Expr, v: Var, d: int) -> None:
    check = unbound_check(g, x, v)
    if check is not None:
        into(g, code, check, d)
    elif v.is_global:
        code.abx(GETG, d, global_index(g, v, x.line))
    elif v.boxed:
        code.abc(GETF, d, code.reg_of(v, x.line), 0)  # its cell
    else:
        code.move(d, code.reg_of(v, x.line))


def func_link(g: Gen, f: Func) -> str:
    if f.index in g.closures:
        return f"{f.module}.{f.name}@{f.line}:{f.col}"
    return f"{f.module}.{f.name}"


def not_none(g: Gen, code: Code, x: Expr, a: Expr, use: str, name: str, d: int) -> None:
    # (a union's word in a register of its own: d is of the member's kind)
    union = union_ok(g, base_ty(a.ty))
    at = d if keeps(g, code, d, [x]) and not union else code.temp(x.line)
    into(g, code, a, at)
    kind = {"attr": 1, "attr_store": 2, "raises": 3, "key": 4}.get(use, 0)
    text = name if kind != 0 else f"{read_place(a)}|{py_name(g, x.ty)}"
    code.abc(NOTNONE, at, kind, 0)
    code.word(g.image.str_const(text.encode("utf-8")))
    if union:
        # (the union's own member: a tuple's is read as the list of its items in some places, Check.as_seq)
        member = x.ty
        match base_ty(a.ty):
            case TUnion(ts):
                others = [t for t in ts if t != TNone()]
                if len(others) == 1:
                    member = others[0]
            case _:
                pass
        member_of_reg(g, code, x.line, at, member, d)
    else:
        code.move(d, at)


def read_place(a: Expr) -> str:
    match a.e:
        case Field(_, f, c):
            return f"field '{f.name}' of '{c.name}'"
        case _:
            return "a value"


def test(g: Gen, code: Code, x: Expr, t: Test, d: int) -> None:
    line = x.line
    a = t.value
    match t.kind:
        case "truth":
            r = expr(g, code, a)
            code.abc(TRUTH, d, r, 0)
            code.word(type_index(g, a.ty, line))
        case "is_none":
            r = expr(g, code, a)
            none = code.temp(line)
            code.abc(LOADNIL, none, 0, 0)
            code.abc(IS, d, r, none)
            if not t.flag:
                code.abc(NOT, d, d, 0)
        case "widen_union":
            into(g, code, a, d)
        case "to_union":
            if not union_ok(g, x.ty):
                raise Unsupported("a union's member in the VM", line)
            # (a list of tuples or of enums' members, and one in a tuple, as typed code keeps it, whose union it
            # may be: dynamic code that reads it has it boxed there, vm_builtin.box)
            if typed_items(g, a.ty):
                into(g, code, a, d)
                return
            r = expr(g, code, a)
            if lists_in_tuple(a.ty):
                code.abc(BOX, d, r, 1)
                code.word(type_index(g, a.ty, line))
                return
            box_reg(g, code, line, a.ty, r, d)
        case "is_instance":
            match a.ty:
                case TUnion(ts) if union_ok(g, a.ty):
                    m = ts[t.member]
                    r = expr(g, code, a)
                    match m:
                        case TClass(c):
                            code.abc(ANYIS, d, r, 1)
                            code.word(classref(g, g.program.classes[c]))
                        case _:
                            code.abc(ANYIS, d, r, 0)
                            code.word(member_kind(g, m, line))
                case _:
                    raise Unsupported("isinstance of a union in the VM", line)
        case "type_of":
            seen = vm_dyn.seen_type(a.ty)
            match seen:
                case TClass(i) if not g.program.classes[i].value:
                    type_of_object(g, code, line, a, d)
                case TOptional(TClass()):
                    type_of_object(g, code, line, a, d)
                case _:
                    vm_dyn.type_ref(g, code, line, seen, d)  # (known when compiling)
        case "instance_of":
            tested = t.cls
            if tested is None:
                raise Unsupported("isinstance of this in the VM", line)
            if len(tested.tparams) > 0:
                # a generic class: its instances are classes of its name and module
                base = code.temps(3, line)
                into(g, code, a, base)
                module = g.python_names.get(tested.module, "")
                code.abx(LOADK, base + 1, g.image.str_const(tested.name.encode("utf-8")))
                code.abx(LOADK, base + 2, g.image.str_const(b"__main__" if module == "" else module.encode("utf-8")))
                native(g, code, base, 3, "type.generic")
                code.move(d, base)
                return
            r = expr(g, code, a)
            code.abc(ISINST, d, r, 0)
            code.word(classref(g, tested))
        case "has_field":
            f = t.field
            owner = class_of(g, a.ty)
            if f is None or owner is None:
                raise Unsupported("hasattr of this in the VM", line)
            if owner.value or not field_may_be_unset(owner, f.name):
                if t.flag:
                    into(g, code, Expr(Test("is_none", a, 0, None, None, False), BOOL, line), d)
                else:
                    code.abc(LOADB, d, 1, 0)
                return
            # its "<set>" bit (None: False)
            w = code.temps(2, line)
            into(g, code, a, w)
            code.abx(LOADI, w + 1, field_index(line, owner, f.name) + BIAS)
            native(g, code, w, 2, "object.field_set")
            code.move(d, w)
        case kind:
            raise NotPorted(kind)


def type_of_object(g: Gen, code: Code, line: int, a: Expr, d: int) -> None:
    """type(x) of an object (or None): its descriptor."""
    base = code.temps(1, line)
    into(g, code, a, base)
    native(g, code, base, 1, "type.of")
    code.move(d, base)


def closure(g: Gen, code: Code, line: int, f: Func, d: int) -> None:
    """A function value with its captures: the values of the outer locals it reads, the cells of those that change."""
    caps = len(f.captures) + (0 if f.captures_self is None else 1)
    base = code.temps(caps, line)
    for i, v in enumerate(f.captures):
        code.abc(MOV, base + i, code.reg_of(v, line), 0)
    if f.captures_self is not None:
        code.abc(MOV, base + caps - 1, code.self_reg, 0)
    code.abc(FUNC, d, 0 if caps == 0 else base, caps)
    # (in a generic function's instance: the closure's instance for the same type arguments)
    link = func_link(g, f)
    code.word(g.image.funcrefs.intern(link if len(BOUND) == 0 else request_closure(g, f, link)))


# -- fields -----------------------------------------------------------------------------------------------


def object_class(g: Gen, c: Cls, o: Expr) -> tuple[Cls | None, Expr]:
    """The class whose field a read or write of o's names, and o typed so: a Protocol's, the class the receiver has
    here; None: a value of any class that conforms, its field found by name."""
    if generic_of(c).kind != "protocol":
        refuse_hosts(c)
        return (c, o)
    t = here_type(g, o)
    k = class_of(g, t)
    if k is not None and generic_of(k).kind != "protocol":
        return (k, Expr(o.e, t, o.line, o.col))
    return (None, o)


def here_type(g: Gen, o: Expr) -> Ty:
    """The type here of o, which the checker types as a type parameter's bound where it is a name of that
    parameter's type: a class the parameter stands for. Another expression typed as a Protocol may be a
    Protocol's value, of any class."""
    match o.e:
        case Local(v):
            t = resolve(g, v.ty)
            match base_ty(t):
                case TClass(i) if generic_of(g.program.classes[i]).kind == "protocol":
                    pass
                case _:
                    return t
        case _:
            pass
    return resolve(g, o.ty)


def get_op(g: Gen, o: Expr, name: str) -> int:
    """A read of a field: checked where it may not be set."""
    match o.ty:
        case TClass(i):
            c = g.program.classes[i]
            return GETFC if not c.value and field_may_be_unset(c, name) else GETF
        case _:
            return GETF


def attr_native(g: Gen, code: Code, line: int, name: str, args: list[Expr], order: list[int], d: int) -> None:
    """A field of a Protocol's value, found by its name (attr.get, attr.set)."""
    base = window(g, code, line, args, order)
    native(g, code, base, len(args), name)
    code.move(d, base)


def read_field(g: Gen, code: Code, line: int, x: Expr, name: str, c: Cls, d: int) -> None:
    k, o = object_class(g, c, x)
    if k is None:
        attr_native(g, code, line, "attr.get", [o, str_expr(name, line)], [0, 1], d)
        return
    r = expr(g, code, o)
    code.abc(get_op(g, o, name), d, r, field_index(line, k, name))


def narrowed_as(g: Gen, code: Code, line: int, a: Expr, c: Cls, attribute: str | None, use: str, name: str, d: int) -> None:
    """The object if it is a c still; otherwise TypeError, or for None read for an attribute (or an attribute only c
    has) CPython's AttributeError."""
    base = code.temps(5, line)
    into(g, code, a, base)
    code.abx(LOADI, base + 1, classref(g, c) + BIAS)
    mode = 3 if attribute is not None else 1 if use == "attr" else 2 if use == "attr_store" else 0
    code.abx(LOADI, base + 2, mode + BIAS)
    place = read_place(a)
    shown = attribute if attribute is not None else name if mode != 0 else ""
    code.abx(LOADK, base + 3, g.image.str_const(b"" if place == "a value" else place.encode("utf-8")))
    code.abx(LOADK, base + 4, g.image.str_const(shown.encode("utf-8")))
    native(g, code, base, 5, "narrowed")
    code.abc(MOV, d, base, 0)


def chain(g: Gen, code: Code, x: Expr, xs: list[Expr], ops: list[str], d: int) -> None:
    """a < b < c: each operand evaluated once, the next only while the comparisons hold."""
    line = x.line
    at = d if keeps(g, code, d, xs) else code.temp(line)
    ends: list[int] = []
    a = held(g, code, xs[0], line)
    for i, op in enumerate(ops):
        b = held(g, code, xs[i + 1], line)
        compare(g, code, line, op, a, b, at)
        if i + 1 < len(ops):
            ends.append(code.jump(JF, at))
            a = b
    code.patch_here(ends)
    code.move(d, at)


def held(g: Gen, code: Code, x: Expr, line: int) -> Expr:
    r = code.temp(line)
    into(g, code, x, r)
    return code.named_reg(-100000 - r, r, x.ty, x.line)


def bool_op(g: Gen, code: Code, line: int, xs: list[Expr], is_and: bool, d: int) -> None:
    at = d if keeps(g, code, d, xs[1:]) else code.temp(line)
    ends: list[int] = []
    for i, a in enumerate(xs):
        into(g, code, a, at)
        if i < len(xs) - 1:
            t = at
            if not is_bool(a.ty):
                t = code.temp(line)
                code.abc(TRUTH, t, at, 0)
                code.word(type_index(g, a.ty, line))
            ends.append(code.jump(JF if is_and else JT, t))
    code.patch_here(ends)
    code.move(d, at)


def one_item(x: Expr) -> Expr | None:
    """The y of a display [y]."""
    match x.e:
        case ListLit([y]):
            return y
        case _:
            return None


def list_display(g: Gen, code: Code, line: int, ty: Ty, xs: list[Expr], d: int) -> None:
    if len(xs) <= MAX_DISPLAY:
        base = code.temps(len(xs), line)
        for i, x in enumerate(xs):
            into(g, code, x, base + i)
        code.abc(NEWLIST, d, base, len(xs))
        code.word(storage_kind(elt_of(line, ty)))
        return
    # a long one is appended to item by item: a function has 256 registers
    elt = elt_of(line, ty)
    at = code.temp(line)
    code.abc(NEWLIST, at, at, 0)
    code.word(storage_kind(elt))
    for x in xs:
        saved = code.top
        r = expr(g, code, x)
        lappend(code, elt, at, r)
        code.top = saved
    code.abc(MOV, d, at, 0)


def pack(g: Gen, code: Code, line: int, elt: Ty, xs: list[Expr], spread: list[bool], d: int) -> None:
    """*args: a tuple[T, ...], a list of the values, each spread one's items extended by."""
    at = code.temp(line)
    code.abc(NEWLIST, at, at, 0)
    code.word(storage_kind(elt))
    for x, whole in zip(xs, spread):
        saved = code.top
        if not whole:
            r = expr(g, code, x)
            lappend(code, elt, at, r)
        else:
            match base_ty(x.ty):
                case TTuple(ts):
                    r = expr(g, code, x)
                    for i in range(len(ts)):
                        t = code.temp(line)
                        code.abc(TGET, t, r, i)
                        lappend(code, elt, at, t)
                case _:
                    base = code.temps(2, line)
                    code.abc(MOV, base, at, 0)
                    into(g, code, x, base + 1)
                    native(g, code, base, 2, "list.extend")
        code.top = saved
    code.abc(MOV, d, at, 0)


def format_(g: Gen, code: Code, line: int, f: Format, d: int) -> None:
    base = code.temps(len(f.parts), line)
    for i, p in enumerate(f.parts):
        x = p.value
        if x is None:
            load_str(g, code, p.text, base + i)
        elif p.digits < 0:
            to_str(g, code, x, base + i)
        else:
            r = expr(g, code, x)
            if kind_of(x.ty) == KI:
                t = code.temp(line)
                code.abc(I2F, t, r, 0)
                r = t
            code.abc(FIXED, base + i, r, p.digits)
    if len(f.parts) == 1:
        code.abc(MOV, d, base, 0)
    else:
        code.abc(JOIN, d, base, len(f.parts))


def to_str(g: Gen, code: Code, x: Expr, d: int) -> None:
    # (an int whose text is tested in its place: made here, on its own line, as a call's)
    was = code.line
    later = False
    match x.e:
        case Call(CBuiltin(b), _, _) if b.cpp == "snakehead::int_text":
            later = x.line > was and was > 0
        case _:
            pass
    if later:
        code.at_line(x.line)
    r = expr(g, code, x)
    if is_str(x.ty):
        code.move(d, r)
    else:
        code.abc(TOSTR, d, r, 0)
        code.word(type_index(g, x.ty, x.line))
    if later:
        code.at_line(was)


def union_member(g: Gen, code: Code, line: int, a: Expr, m: Ty, d: int) -> None:
    """Union a's member m (where the narrowing made sure of it) into d: a scalar unboxed, an object's word."""
    match base_ty(m):
        case TNone():
            code.abc(LOADNIL, d, 0, 0)
        case TUnion():
            into(g, code, a, d)  # a member that is a union itself: the same Any
        case TClass(c) if generic_of(g.program.classes[c]).kind == "protocol":
            into(g, code, a, d)  # the object itself, of any class that conforms
        case _:
            member_of_reg(g, code, line, expr(g, code, a), m, d)


def member_of_reg(g: Gen, code: Code, line: int, r: int, m: Ty, d: int) -> None:
    """The member m of a union in register r into d."""
    match base_ty(m):
        case TUnion():
            code.move(d, r)
        case (TClass(c) | TOptional(TClass(c))) if generic_of(g.program.classes[c]).kind == "protocol":
            code.move(d, r)
        case TOptional(e):  # (T | None of a T that is an X | None: None, or the X, a reference)
            saved = code.top
            t = code.temp(line)
            code.abc(ANYIS, t, r, 0)
            code.word(type_index(g, TNone(), line))
            some = code.jump(JF, t)
            code.top = saved
            code.abc(LOADNIL, d, 0, 0)
            after = code.jump(JMP, 0)
            code.patch_here([some])
            member_of_reg(g, code, line, r, e, d)
            code.patch_here([after])
        case TClass(c) if not g.program.classes[c].builtin:
            code.abc(UNBOX, d, r, 3)
            code.word(classref(g, g.program.classes[c]))
            code.word(0)
        case TInt():
            code.abc(UNBOX, d, r, 6)  # (a bool that dynamic code gave: the int it is)
            code.word(type_index(g, m, line))
            code.word(0)
        case _:
            code.abc(UNBOX, d, r, 2)
            code.word(type_index(g, m, line))
            code.word(0)


def box_reg(g: Gen, code: Code, line: int, ty: Ty, r: int, d: int) -> None:
    """Register r's value of type ty, boxed as an Any into register d."""
    # (typed code keeps a tuple's lists as they are; dynamic code reads lists of Anys)
    member = 0 if in_dynamic(g) else 1
    if enum_of(g, ty) is not None:
        code.abc(BOX, d, r, member)  # (an object of its type and position)
        code.word(type_index(g, ty, line))
        return
    match base_ty(ty):
        case TNone():
            code.abc(LOADNIL, d, 0, 0)
        case t if is_boxed_type(t):
            code.abc(BOX, d, r, member)
            code.word(type_index(g, ty, line))
        case t if member == 0 and is_tuple_list(t):
            code.abc(BOX, d, r, 0)
            code.word(type_index(g, ty, line))
        case TUnion():
            if not union_ok(g, ty):
                raise Unsupported("this boxed as an Any in the VM", line)
            code.abc(MOV, d, r, 0)
        case TOptional(e) if kind_of(e) != KR:
            raise Unsupported("this boxed as an Any in the VM", line)
        case _:
            code.abc(MOV, d, r, 0)


def in_dynamic(g: Gen) -> bool:
    return g.program.modules[-1].dynamic


def typed_items(g: Gen, t: Ty) -> bool:
    """A list whose items typed code does not keep as Anys do, and the list does not say so: tuples and enums'
    members."""
    match base_ty(t):
        case TList(e):
            if enum_of(g, e) is not None:
                return True
            match base_ty(e):
                case TTuple() | TTupleOf():
                    return True
                case _:
                    return typed_items(g, e)
        case _:
            return False


def lists_in_tuple(t: Ty) -> bool:
    """A tuple with a list in it, in a tuple of its own too."""
    match base_ty(t):
        case TTuple(ts):
            for u in ts:
                if is_list_or_tuple_with(u):
                    return True
            return False
        case TTupleOf(e):
            return is_list_or_tuple_with(e)
        case _:
            return False


def is_list_or_tuple_with(t: Ty) -> bool:
    match base_ty(t):
        case TList():
            return True
        case _:
            return lists_in_tuple(t)


def is_tuple_list(t: Ty) -> bool:
    match t:
        case TList(TTuple() | TTupleOf()):
            return True
        case _:
            return False


def is_boxed_type(t: Ty) -> bool:
    """A type (base_ty's) whose values BOX makes an Any of."""
    match t:
        case TInt() | TFloat() | TBool() | TTuple() | TTupleOf() | TType() | TPlain("exception_type"):
            return True
        case TOptional(TType() | TPlain("exception_type")):
            return True
        case _:
            return False


def is_view(t: Ty) -> bool:
    match base_ty(t):
        case TDictView():
            return True
        case _:
            return False


# -- operators ------------------------------------------------------------------------------------------


def fixed_call(g: Gen, code: Code, line: int, w: int, op: int, a: Expr, b: Expr | None, d: int) -> None:
    """fixed.op of a and b (an int 0 where b is None): the width w, the operation op."""
    base = code.temps(3, line)
    into(g, code, a, base)
    if b is None:
        code.abx(LOADI, base + 1, BIAS)
    else:
        into(g, code, b, base + 1)
    code.abx(LOADI, base + 2, op * 16 + w + BIAS)
    native(g, code, base, 3, "fixed.op")
    code.move(d, base)


def fixed_opcode(line: int, op: str) -> int:
    match op:
        case "add":
            return 0
        case "sub":
            return 1
        case "mult":
            return 2
        case "floordiv":
            return 3
        case "mod":
            return 4
        case "bitand":
            return 5
        case "bitor":
            return 6
        case "bitxor":
            return 7
        case "lshift":
            return 8
        case "rshift":
            return 9
        case _:
            raise Unsupported("this operator on a fixed-width integer in the VM", line)


def arith_op(line: int, k: int, op: str) -> int:
    ints = k == KI
    match op:
        case "add":
            return ADDI if ints else ADDF
        case "sub":
            return SUBI if ints else SUBF
        case "mult":
            return MULI if ints else MULF
        case "floordiv":
            return FDIVI if ints else FDIVF
        case "mod":
            return MODI if ints else MODF
        case "pow":
            return POWI if ints else POWF
        case "div":
            return DIVI if ints else DIVF
        case "bitand" if ints:
            return BAND
        case "bitor" if ints:
            return BOR
        case "bitxor" if ints:
            return BXOR
        case "lshift" if ints:
            return SHL
        case "rshift" if ints:
            return SHR
        case _:
            raise Unsupported("this operator here", line)


def arith(g: Gen, code: Code, fresh: bool, line: int, ty: Ty, op: str, a: Expr, b: Expr, d: int) -> None:
    if is_set(ty):
        vm_dyn.set_arith(g, code, line, op, a, b, d)
        return
    if op == "bitor" and is_adict(ty):
        into(g, code, vm_dyn.dyn("or", ty, line, [a, b]), d)
        return
    t = base_ty(ty)
    match t:
        case TInt() | TBool() | TFloat():
            w = fixed_width(ty)
            if w >= 0:
                fixed_call(g, code, line, w, fixed_opcode(line, op), a, b, d)
                return
            k = kind_of(ty)
            if k == KF and op == "div" and kind_of(a.ty) == KI and kind_of(b.ty) == KI:
                ra = expr(g, code, a)
                rb = expr(g, code, b)
                code.abc(DIVI, d, ra, rb)
                return
            ra = chain_operand(g, code, fresh, a, d)
            rb = expr(g, code, b)
            code.abc(arith_op(line, k, op), d, ra, rb)
        case TStr() if op == "add":
            ra = chain_operand(g, code, fresh, a, d)
            rb = expr(g, code, b)
            code.abc(CONCAT, d, ra, rb)
        case TStr() if op == "mult":
            # (n * s: each evaluated in turn)
            ra = expr(g, code, a)
            rb = expr(g, code, b)
            if is_str(a.ty):
                code.abc(STRMUL, d, ra, rb)
            else:
                code.abc(STRMUL, d, rb, ra)
        case TArray() if op == "add":
            vm_dyn.bytes_native(g, code, line, "arr.add", [a, b], [0, 1], d)
        case TArray() if op == "mult":
            if is_int(a.ty):
                vm_dyn.bytes_native(g, code, line, "arr.mul", [b, a], [1, 0], d)
            else:
                vm_dyn.bytes_native(g, code, line, "arr.mul", [a, b], [0, 1], d)
        case TBytes() | TByteArray() if op == "add":
            vm_dyn.bytes_native(g, code, line, "b.add", [a, b], [0, 1], d)
        case TBytes() | TByteArray() if op == "mult":
            # b * n or n * b: each evaluated in turn, the bytes first to the native
            if is_int(a.ty):
                vm_dyn.bytes_native(g, code, line, "b.mul", [b, a], [1, 0], d)
            else:
                vm_dyn.bytes_native(g, code, line, "b.mul", [a, b], [0, 1], d)
        case TDict(k_ty, v_ty) if op == "bitor" and dict_typed(k_ty, v_ty):
            # d | e: a copy of d, e merged into it
            ra = expr(g, code, a)
            base = code.temps(2, line)
            code.abc(MOV, base, ra, 0)
            native(g, code, base, 1, "dict.copy")
            into(g, code, b, base + 1)
            native(g, code, base, 2, "dict.merge")
            code.move(d, base)
        case TTuple() if op == "add":
            # t + u of fixed tuples: a tuple of their items
            ra = expr(g, code, a)
            rb = expr(g, code, b)
            na = tuple_len(a.ty)
            nb = tuple_len(b.ty)
            base = code.temps(na + nb, line)
            for i in range(na):
                code.abc(TGET, base + i, ra, i)
            for i in range(nb):
                code.abc(TGET, base + na + i, rb, i)
            code.abc(NEWTUP, d, base, na + nb)
            code.word(tuple_type(g, ty, line))
        case TList() | TTupleOf() if op == "add":
            ra = expr(g, code, a)
            rb = expr(g, code, b)
            base = code.temps(2, line)
            code.abc(MOV, base, ra, 0)
            native(g, code, base, 1, "list.copy")
            code.abc(MOV, base + 1, rb, 0)
            made = code.temp(line)
            code.abc(MOV, made, base, 0)
            native(g, code, base, 2, "list.extend")
            code.abc(MOV, d, made, 0)
        case TList() if op == "mult" and (one_item(a) is not None or one_item(b) is not None):
            # [x] * n: one list, x n times in it
            base = code.temps(3, line)
            x = one_item(a)
            if x is not None:
                into(g, code, x, base + 1)
                into(g, code, b, base + 2)
            else:
                into(g, code, a, base + 2)
                x = one_item(b)
                if x is not None:
                    into(g, code, x, base + 1)
            code.abc(NEWLIST, base, base, 0)
            code.word(storage_kind(elt_of(line, b.ty if one_item(a) is None else a.ty)))
            made = code.temp(line)
            code.abc(MOV, made, base, 0)
            native(g, code, base, 3, "list.fill")
            code.abc(MOV, d, made, 0)
        case TList() | TTupleOf() if op == "mult":
            base = code.temps(2, line)
            if is_int(a.ty) or is_bool(a.ty):
                into(g, code, a, base + 1)
                into(g, code, b, base)
            else:
                into(g, code, a, base)
                into(g, code, b, base + 1)
            native(g, code, base, 2, "list.repeat")
            code.move(d, base)
        case _:
            raise Unsupported("arithmetic of this type in the VM", line)


def tuple_len(t: Ty) -> int:
    match base_ty(t):
        case TTuple(ts):
            return len(ts)
        case _:
            return 0


def cmp_code(op: str) -> int:
    """A comparison's place in EQI, NEI, LTI, LEI, GTI, GEI (and their like)."""
    match op:
        case "eq":
            return 0
        case "ne":
            return 1
        case "lt":
            return 2
        case "le":
            return 3
        case "gt":
            return 4
        case "ge":
            return 5
        case _:
            return -1


def by_methods(g: Gen, t: Ty) -> Cls | None:
    """The class whose methods an order of two values of the type asks: a type parameter's that stands for one here."""
    match base_ty(t):
        case TClass(i):
            c = g.program.classes[i]
            return None if ordered_by_fields(c) else c
        case _:
            return None


ORDER_METHOD = {"lt": "__lt__", "le": "__le__", "gt": "__gt__", "ge": "__ge__"}
MIRRORED = {"lt": "gt", "gt": "lt", "le": "ge", "ge": "le"}
REFLECTED_FIRST = Builtin("runtime", "", None, "function", "snakehead::reflected_first", False, False)


def order_objects(g: Gen, code: Code, line: int, c: Cls, op: str, a: Expr, b: Expr, d: int) -> None:
    """The left one's method, or the right one's mirrored first where its class derives from the left's."""
    ra = code.temp(line)
    into(g, code, a, ra)
    rb = code.temp(line)
    into(g, code, b, rb)
    x = code.reg_local(ra, a.ty, line)
    y = code.reg_local(rb, b.ty, line)
    asked = order_call(c, op, x, y, line)
    if len(generic_of(c).subclasses) > 0:
        first = Expr(Call(CBuiltin(REFLECTED_FIRST), [x, y], [0, 1]), BOOL, line)
        asked = Expr(IfExp(first, order_call(c, MIRRORED[op], y, x, line), asked), BOOL, line)
    into(g, code, asked, d)


def order_call(c: Cls, op: str, x: Expr, y: Expr, line: int) -> Expr:
    m = find_method(c, ORDER_METHOD[op])
    if m is None:
        raise Unsupported(f"{c.name} has no {ORDER_METHOD[op]}", line)
    return Expr(Call(CMethod(m), [x, y], [0, 1]), BOOL, line)


def compare(g: Gen, code: Code, line: int, op: str, a: Expr, b: Expr, d: int) -> None:
    if vm_dyn.compare_views(g, code, line, op, a, b, d):
        return
    member = op in ("in", "not_in")
    held = is_set(b.ty) or is_adict(b.ty)
    if is_adict(b.ty) and op in ("eq", "ne") and a.ty == b.ty and typed_inside(g, b.ty):
        held = False
    if held or (is_set(a.ty) and not member) or (a.ty == ANY and b.ty == ANY):
        left = any_box(a) if held and member else a
        into(g, code, vm_dyn.dyn(vm_dyn.cmp_op(op), BOOL, line, [left, b]), d)
        return
    if op in ("in", "not_in"):
        contains(g, code, line, a, b, d)
        if op == "not_in":
            code.abc(NOT, d, d, 0)
        return
    ra = expr(g, code, a)
    rb = expr(g, code, b)
    if op in ("is", "is_not"):
        code.abc(IS, d, ra, rb)
        if op == "is_not":
            code.abc(NOT, d, d, 0)
        return
    ka = kind_of(a.ty)
    kb = kind_of(b.ty)
    c = cmp_code(op)
    if ka != kb and ka != KR and kb != KR:
        # an int (or a bool) against a float: compared exactly, as CPython does
        code.abc(CMPIF, d, ra, rb)
        code.word(c | (8 if ka == KF else 0))
        return
    match base_ty(a.ty):
        case TInt() | TBool():
            code.abc(EQI + c, d, ra, rb)
        case TFloat():
            code.abc(EQF + c, d, ra, rb)
        case TStr():
            code.abc(EQS + c, d, ra, rb)
        case TClass(i) if c >= 2 and ordered_by_fields(g.program.classes[i]):
            code.abc(ORD, d, ra, rb)
            code.word(type_index(g, a.ty, line) | c - 1 << 29)
        case TBytes() | TByteArray() if c >= 2:
            # bytes in order (b.cmp's -1, 0 or 1 against 0)
            base = code.temps(2, line)
            code.abc(MOV, base, ra, 0)
            code.abc(MOV, base + 1, rb, 0)
            native(g, code, base, 2, "b.cmp")
            code.abx(LOADI, base + 1, BIAS)
            code.abc(EQI + c, d, base, base + 1)
        case TArray():
            # by the first items that differ, a nan's order false whatever the operator; equal to itself
            # no more than its items are
            base = code.temps(2, line)
            code.abc(MOV, base, ra, 0)
            code.abc(MOV, base + 1, rb, 0)
            native(g, code, base, 2, "arr." + ("eq", "ne", "lt", "le", "gt", "ge")[c])
            code.abc(MOV, d, base, 0)
        case TList() | TTupleOf() | TTuple() if c >= 2:
            # in order item by item, then by length (ORD's word: 1 <, 2 <=, 3 >, 4 >= in its top bits)
            code.abc(ORD, d, ra, rb)
            code.word(type_index(g, a.ty, line) | c - 1 << 29)
        case _:
            if c >= 2:
                raise Unsupported("comparing values of this type in the VM", line)
            # (of objects: the class's __eq__ or __ne__ where it has one, vm.cpp's user_compare)
            code.abc(EQT, d, ra, rb)
            code.word(type_index(g, a.ty, line) | c << 31)


def contains(g: Gen, code: Code, line: int, a: Expr, b: Expr, d: int) -> None:
    rx = expr(g, code, a)
    rc = expr(g, code, b)
    match base_ty(b.ty):
        case TList(t) | TTupleOf(t):
            code.abc(LIN, d, rx, rc)
            code.word(type_index(g, t, line))
        case TDict():
            code.abc(DIN, d, rx, rc)
        case TStr():
            code.abc(SIN, d, rx, rc)
        case TTuple(ts) if all(base_ty(u) == base_ty(a.ty) for u in ts):
            # in a fixed tuple: == with each item in turn (itself first: EQT's bit), the first equal one ending it
            one = code.temp(line)
            ends: list[int] = []
            for i in range(len(ts)):
                code.abc(TGET, one, rc, i)
                code.abc(EQT, one, one, rx)
                code.word(type_index(g, a.ty, line) | 1 << 30)
                jf = code.jump(JF, one)
                code.abc(LOADB, d, 1, 0)
                ends.append(code.jump(JMP, 0))
                code.patch(jf, code.here())
            code.abc(LOADB, d, 0, 0)
            code.patch_here(ends)
        case _:
            raise Unsupported("`in` of this in the VM", line)


def cond(g: Gen, code: Code, c: Expr) -> int:
    """A condition's register: a bool."""
    r = expr(g, code, c)
    if is_bool(c.ty):
        return r
    t = code.temp(c.line)
    code.abc(TRUTH, t, r, 0)
    code.word(type_index(g, c.ty, c.line))
    return t


def jump_unless(g: Gen, code: Code, c: Expr) -> int:
    """A jump taken when the condition is false, to patch: for a comparison of two ints or two floats one
    instruction (JFLTI a b), otherwise the condition's bool, then JF."""
    match c.e:
        case Compare(op, a, b):
            k = cmp_code(op)
            ka = kind_of(a.ty)
            if k >= 0 and ka != KR and ka == kind_of(b.ty):
                ra = expr(g, code, a)
                rb = expr(g, code, b)
                return code.jump_words((JFEQF if ka == KF else JFEQI) + k, ra, rb, 0)
        case _:
            pass
    r = cond(g, code, c)
    return code.jump(JF, r)


def narrowed_tuple(a: Expr) -> Expr | None:
    """The Any of a local read as the tuple isinstance() showed it to be: its items and its length are read there,
    as a tuple[Any, ...] of it is a copy."""
    match a.e:
        case Call(CBuiltin(Builtin("any_get", of=TTupleOf(TAny()))), [x]):
            match x.e:
                case Local():
                    return x
                case _:
                    return None
        case _:
            return None


def index(g: Gen, code: Code, line: int, a: Expr, i: Expr, d: int) -> None:
    if is_adict(a.ty):
        item = vm_dyn.dyn("getitem", ANY, line, [a, any_box(i)])
        into(g, code, vm_dyn.dyn_to(vm_dyn.key_value(a.ty)[1], line, item), d)
        return
    narrowed = narrowed_tuple(a)
    if narrowed is not None:
        into(g, code, vm_dyn.dyn("getitem", ANY, line, [narrowed, any_box(i)]), d)
        return
    match base_ty(a.ty):
        case TBytes() | TByteArray() | TArray():
            vm_dyn.bytes_native(g, code, line, vm_dyn.raw_native(a.ty, "get"), [a, i], [0, 1], d)
        case TList(e):
            ra = expr(g, code, a)
            ri = expr(g, code, i)
            lget(code, e, d, ra, ri)
        case TTupleOf():
            base = code.temps(2, line)
            into(g, code, a, base)
            into(g, code, i, base + 1)
            native(g, code, base, 2, "tupleof.get")
            code.move(d, base)
        case TStr():
            ra = expr(g, code, a)
            ri = expr(g, code, i)
            code.abc(SGET, d, ra, ri)
        case TDict():
            ra = expr(g, code, a)
            ri = expr(g, code, i)
            key_there(g, code, line, a.ty, ra, ri)
            code.abc(DGET, d, ra, ri)
        case TTuple():
            match i.e:
                case IntLit(n):
                    ra = expr(g, code, a)
                    code.abc(TGET, d, ra, n)
                case _:
                    raise Unsupported("a tuple indexed by a variable in the VM", line)
        case _:
            raise Unsupported("indexing this in the VM", line)


def named_key(g: Gen, k: Ty) -> bool:
    return enum_of(g, k) is not None or is_bool(k)


def key_there(g: Gen, code: Code, line: int, ty: Ty, rd: int, rk: int) -> None:
    """Before an operation that raises KeyError where dict rd lacks the key rk: an enum's member or a bool is
    an int in the dict, so the error is raised here, where the key's type is known (dict.no_key)."""
    match base_ty(ty):
        case TDict(k, _) if named_key(g, k):
            saved = code.top
            t = code.temp(line)
            code.abc(DIN, t, rk, rd)
            there = code.jump(JT, t)
            box_reg(g, code, line, k, rk, t)
            native(g, code, t, 1, "dict.no_key")
            code.patch(there, code.here())
            code.top = saved
        case _:
            pass


# -- calls ------------------------------------------------------------------------------------------------


def window(g: Gen, code: Code, line: int, args: list[Expr], written: list[int]) -> int:
    """A call's arguments into registers at the top, in their evaluation order."""
    order = full_order(len(args), written)
    if all(i == k for k, i in enumerate(order)):
        # in their order: each register taken as its argument comes, so that a chain of calls takes one
        # more for each, not a window
        first = code.top
        for x in args:
            r = code.temp(line)
            into(g, code, x, r)
        return first
    base = code.temps(len(args), line)
    for i in order:
        into(g, code, args[i], base + i)
    return base


def call(g: Gen, code: Code, x: Expr, callee: Callee, args: list[Expr], order: list[int], d: int) -> None:
    line = x.line
    match callee:
        case CFunc(f):
            if f.cpp.startswith(SYSTEM_WRAPPER):
                # a function of the system that stdlib/ calls (snakehead_system): a native of a desktop's shvm
                base = window(g, code, line, args, order)
                native(g, code, base, len(args), "sys:" + f.name)
                code.move(d, base)
                return
            if f.host:
                raise NotPorted("hosts")
            base = window(g, code, line, args, order)
            code.abc(CALL, base, len(args), 0)
            code.word(g.image.funcrefs.intern(f"{f.module}.{f.name}"))
            code.move(d, base)
        case CCtor(c, leading):
            if c.kind == "erased" and len(args) == 1:
                # a value stored as a Protocol: the object itself (its methods and fields found by name)
                into(g, code, args[0], d)
            else:
                construct(g, code, line, c, leading, args, order, d)
        case CBuiltin(b):
            vm_builtin.builtin(g, code, x, b, args, order, d)
        case CMethod(m):
            method_call(g, code, line, m, m.is_virtual, args, order, d)
        case CSuper(m):
            method_call(g, code, line, m, False, args, order, d)
        case CGeneric(f, targs):
            if f.host:
                raise Unsupported("a host function in the VM", line)
            link = request_func(g, line, f, [resolve(g, u) for u in targs], func_link(g, f))
            base = window(g, code, line, args, order)
            code.abc(CALL, base, len(args), 0)
            code.word(g.image.funcrefs.intern(link))
            code.move(d, base)
        case CGenericMethod(m, targs):
            if m.is_virtual:
                raise Unsupported("a generic method that a subclass overrides in the VM", line)
            # (of a generic class: the method of the receiver's instance, in its arguments too)
            owner: Cls | None = None
            if generic_class(m.cls):
                receiver = class_of(g, args[0].ty)
                owner = instance_above(g, m.cls if receiver is None else receiver, generic_of(m.cls))
            link = request_meth(g, line, owner, m, [resolve(g, u) for u in targs], meth_link(m))
            base = window(g, code, line, args, order)
            code.abc(CALL, base, len(args), 0)
            code.word(g.image.funcrefs.intern(link))
            code.move(d, base)


def receiver_class(g: Gen, o: Expr) -> Cls | None:
    """The class whose method a Protocol's is here: the one the receiver's type parameter stands for."""
    match base_ty(here_type(g, o)):
        case TClass(i):
            c = g.program.classes[i]
            return None if c.builtin or generic_of(c).kind == "protocol" else c
        case _:
            return None


def method_call(g: Gen, code: Code, line: int, named: Meth, virtual: bool, given: list[Expr], order: list[int], d: int) -> None:
    m = named
    args = given
    if m.host:
        raise NotPorted("hosts")
    if generic_of(m.cls).kind == "protocol":
        k = receiver_class(g, args[0])
        found = None if k is None else find_method(k, m.name)
        if k is not None and found is not None:
            m = found
            virtual = m.is_virtual
            # (the receiver as that class: a method of a generic class above it is its instance's)
            args = [Expr(args[0].e, TClass(k.index), args[0].line, args[0].col)] + args[1:]
        elif m.user_property:
            # a Protocol's property that a field of the class gives, or one of a Protocol's value, found by its name
            o = args[0] if k is None else Expr(args[0].e, TClass(k.index), args[0].line, args[0].col)
            read_field(g, code, line, o, m.name, m.cls if k is None else k, d)
            return
    if is_default_text(m):
        default_text(g, code, line, m, args, d)
        return
    base = window(g, code, line, args, order)
    if generic_of(m.cls).kind == "protocol":
        # on a Protocol's value: the method its class has by that name
        code.abc(CALLM, base, len(args), 0)
        code.word(g.image.str_const(m.name.encode("utf-8")))
    elif virtual:
        code.abc(CALLV, base, len(args), 0)
        code.word(vslot(line, m))
    else:
        code.abc(CALL, base, len(args), 0)
        code.word(g.image.funcrefs.intern(link_on(g, args[0], m)))
    code.move(d, base)


def default_text(g: Gen, code: Code, line: int, m: Meth, args: list[Expr], d: int) -> None:
    """The __str__ or __format__ a class with a __repr__ gets: the object's text, which the VM finds itself."""
    if m.name == "__str__":
        r = expr(g, code, args[0])
        code.abc(TOSTR, d, r, 0)
        code.word(type_index(g, args[0].ty, line))
        return
    if len(args) != 2:
        raise Unsupported("a format spec on an object in the VM", line)
    # object.__format__(self, spec): str(self), or TypeError for a spec that is not empty
    base = code.temps(3, line)
    r = expr(g, code, args[0])
    code.abc(TOSTR, base, r, 0)
    code.word(type_index(g, args[0].ty, line))
    into(g, code, args[1], base + 1)
    code.abc(MOV, base + 2, r, 0)
    native(g, code, base, 3, "object.format")
    code.move(d, base)


def argument_type(g: Gen, line: int, m: Meth, args: list[Expr], name: str) -> Ty:
    """The type of the argument given where a parameter's type is the type parameter `name`."""
    for p, x in zip(m.params, args):
        if p.ty == TVar(name):
            return resolve(g, x.ty)
    raise Unsupported("a generic __init__ whose type parameter no argument gives in the VM", line)


def has_init(c: Cls) -> bool:
    """Whether making an object runs an __init__: its own, an inherited one, or one a dataclass generates."""
    k: Cls | None = generic_of(c)
    while k is not None:
        if k.dataclass or own_init(k) is not None:
            return True
        k = None if k.base is None else generic_of(k.base)
    return False


def construct(g: Gen, code: Code, line: int, c: Cls, leading: int, args: list[Expr], order: list[int], d: int) -> None:
    if is_exception_class(c) and (c.builtin or not has_init(c)):
        new_exception(g, code, line, c, args, order, d)
    else:
        new_object(g, code, line, c, leading, args, order, d)


def new_object(g: Gen, code: Code, line: int, c: Cls, leading: int, args: list[Expr], order: list[int], d: int) -> None:
    refuse_hosts(c)
    o = code.temp(line)
    code.abx(NEW, o, classref(g, c))
    if generic_of(c).kind == "typed_dict":
        # its keys: those given, in the order given
        base = code.temps(1 + len(order), line)
        code.abc(MOV, base, o, 0)
        for j, k in enumerate(order):
            code.abx(LOADI, base + 1 + j, k + BIAS)
        native(g, code, base, 1 + len(order), "td.init")
    if not generic_of(c).dataclass:
        # a plain class's fields with a value in the class body
        for f in all_fields(c):
            if f.default is not None:
                r = expr(g, code, f.default)
                code.abc(SETF, o, field_index(line, c, f.name), r)
    source: Cls | None = generic_of(c)
    link = ""
    while source is not None and link == "":
        m = own_init(source)
        if m is not None:
            if len(m.tparams) > 0:
                # a generic __init__ (a Protocol's wrapper over an object): its instance for the arguments' types
                targs = [argument_type(g, line, m, args, name) for name in m.tparams]
                link = request_meth(g, line, inst(g, c) if generic_class(m.cls) else None, m, targs, meth_link(m))
            else:
                link = mlink(g, c, m)
        elif source.dataclass:
            link = dc_link(g, c, source)
        else:
            source = None if source.base is None else generic_of(source.base)
    if link != "":
        base = code.temps(1 + len(args), line)
        code.abc(MOV, base, o, 0)
        for i in full_order(len(args), order):
            into(g, code, args[i], base + 1 + i)
        if leading > 0 and is_exception_class(c):
            # a program's exception class: its first arguments are its args as well, set before its
            # __init__ runs (BaseException.__new__)
            anys: list[int] = []
            for i in range(leading):
                t = code.temp(line)
                box_reg(g, code, line, args[i].ty, base + 1 + i, t)
                anys.append(t)
            set_args(g, code, line, o, anys)
        code.abc(CALL, base, 1 + len(args), 0)
        code.word(g.image.funcrefs.intern(link))
    elif len(args) > 0:
        raise Unsupported("arguments to a class without __init__", line)
    code.abc(MOV, d, o, 0)


def unbox(x: Expr) -> Expr:
    match x.e:
        case Call(CBuiltin(Builtin("any_box")), [y], _):
            return y
        case _:
            return x


def any_box(x: Expr) -> Expr:
    """x as an Any. (A list of typed tuples stays as it is, "held": the set's or the dict's type says what it holds.)"""
    match base_ty(x.ty):
        case TAny():
            return x
        case _:
            return Expr(Call(CBuiltin(Builtin("any_box", "held", None, "form", "", False, False)), [x], [0]), ANY, x.line)


def new_exception(g: Gen, code: Code, line: int, c: Cls, args: list[Expr], order: list[int], d: int) -> None:
    """A built-in exception, or a script one without an __init__: made from its message."""
    plain = [unbox(x) for x in args]
    if len(plain) == 0:
        code.abc(NEWEXC, d, 0, 0)
        code.word(classref(g, c))
        return
    if len(plain) == 1 and is_str(plain[0].ty):
        r = expr(g, code, plain[0])
        code.abc(NEWEXC, d, r, 1)
        code.word(classref(g, c))
        return
    # its args as Anys (str(e) and repr(e) show each as CPython does): made with none, then set
    # (exc.setargs) from a window of the exception and its arguments, boxed
    boxed = [any_box(x) for x in plain]
    n = len(boxed)
    values = code.temps(n, line)
    for i in full_order(n, order):
        into(g, code, boxed[i], values + i)
    e = code.temp(line)
    code.abc(NEWEXC, e, 0, 0)
    code.word(classref(g, c))
    code.abc(MOV, d, set_args(g, code, line, e, [values + i for i in range(n)]), 0)


def set_args(g: Gen, code: Code, line: int, e: int, anys: list[int]) -> int:
    """Exception e's args set from registers, each holding an Any; the register of the exception, which for
    an OSError made from an errno is another object."""
    w = code.temps(1 + len(anys), line)
    code.abc(MOV, w, e, 0)
    for i, r in enumerate(anys):
        code.abc(MOV, w + 1 + i, r, 0)
    native(g, code, w, 1 + len(anys), "exc.setargs")
    return w


# The modules of this cycle: after the definitions they import from here.
from vm import vm_builtin  # noqa: E402
from vm import vm_dyn  # noqa: E402
from vm import vm_stmt  # noqa: E402
