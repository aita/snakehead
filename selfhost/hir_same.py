# SPDX-License-Identifier: MIT
"""Whether two pieces of HIR are the same but for how their variables, statements and allocation sites are numbered: each of
one stands for one of the other, from where both are first met. What the port of the checker makes is compared with what
the compiler made so."""

from __future__ import annotations

import hir
from hir import Callee, Cls, Expr, Func, Meth, Stmt, StmtDesc, Var


class Same:
    def __init__(self) -> None:
        self.vars: dict[int, int] = {}  # ours, and which of the compiler's each is
        self.their_vars: dict[int, int] = {}
        self.sites: dict[int, int] = {}
        self.where = ""  # the first difference

    def said(self, same: bool, what: str) -> bool:
        if not same and self.where == "":
            self.where = what
        return same

    def var(self, a: Var | None, b: Var | None) -> bool:
        if a is None or b is None:
            return self.said(a is None and b is None, "a variable that is not there")
        if a is b:
            return True
        if a.id not in self.vars and b.id not in self.their_vars:
            self.vars[a.id] = b.id
            self.their_vars[b.id] = a.id
        if self.vars.get(a.id, 0) != b.id:
            return self.said(False, f"variable {a.name}, not {b.name}")
        named = a.name == b.name and a.cpp_name == b.cpp_name and a.module == b.module
        flags = a.is_global == b.is_global and a.boxed == b.boxed and a.rebound == b.rebound
        return self.said(named and flags and a.ty == b.ty, f"variable {b.name}'s record")

    def var_list(self, a: list[Var], b: list[Var]) -> bool:
        return self.said(len(a) == len(b), "the number of variables") and all(self.var(x, y) for x, y in zip(a, b))

    def func(self, a: Func, b: Func) -> bool:
        return self.said(a is b, f"function {b.name}")

    def meth(self, a: Meth, b: Meth) -> bool:
        return self.said(a is b, f"method {b.name}")

    def cls(self, a: Cls | None, b: Cls | None) -> bool:
        if a is None or b is None:
            return self.said(a is None and b is None, "a class that is not there")
        return self.said(a is b, f"class {b.name}")

    # -- expressions --

    def exprs(self, a: list[Expr], b: list[Expr]) -> bool:
        return self.said(len(a) == len(b), "the number of operands") and all(self.expr(x, y) for x, y in zip(a, b))

    def expr(self, a: Expr, b: Expr) -> bool:
        if a is b:
            return True
        same = a.line == b.line and a.col == b.col and a.ty == b.ty
        same = same and self.desc(a, b) and self.exprs(hir.children(a), hir.children(b))
        return self.said(same, f"the expression at {b.line}:{b.col}")

    def callee(self, a: Callee, b: Callee) -> bool:
        match a, b:
            case hir.CFunc(f1), hir.CFunc(f2):
                return self.func(f1, f2)
            case hir.CGeneric(f1, ts1), hir.CGeneric(f2, ts2):
                return self.func(f1, f2) and self.said(ts1 == ts2, "type arguments")
            case hir.CMethod(m1), hir.CMethod(m2):
                return self.meth(m1, m2)
            case hir.CGenericMethod(m1, ts1), hir.CGenericMethod(m2, ts2):
                return self.meth(m1, m2) and self.said(ts1 == ts2, "type arguments")
            case hir.CSuper(m1), hir.CSuper(m2):
                return self.meth(m1, m2)
            case hir.CCtor(c1, k1, s1), hir.CCtor(c2, k2, s2):
                if s1 not in self.sites:
                    self.sites[s1] = s2
                return self.cls(c1, c2) and self.said(k1 == k2 and self.sites[s1] == s2, "a constructor")
            case hir.CBuiltin(b1), hir.CBuiltin(b2):
                return self.said(b1 == b2, f"the built-in {b2.op} {b2.name}{b2.cpp}")
            case _:
                return self.said(False, "what is called")

    def desc(self, a: Expr, b: Expr) -> bool:
        """The node itself, without the expressions inside it."""
        match a.e, b.e:
            case hir.IntLit(n1), hir.IntLit(n2):
                return self.said(n1 == n2, "an int")
            case hir.FloatLit(_, n1), hir.FloatLit(_, n2):
                return self.said(n1 == n2, "a float")
            case hir.StrLit(_, data1, bytes1), hir.StrLit(_, data2, bytes2):
                return self.said(data1 == data2 and bytes1 == bytes2, "a str")
            case hir.Leaf(kind1, n1, m1, of1), hir.Leaf(kind2, n2, m2, of2):
                return self.said(kind1 == kind2 and n1 == n2 and m1 == m2 and of1 == of2, "a value")
            case hir.Local(v1), hir.Local(v2):
                return self.var(v1, v2)
            case hir.ConstRef(k1), hir.ConstRef(k2):
                return self.said(k1 is k2, "a constant")
            case hir.Field(_, field1, c1), hir.Field(_, field2, c2):
                return self.said(field1 is field2, f"field {field2.name}") and self.cls(c1, c2)
            case hir.Call(to1, _, order1), hir.Call(to2, _, order2):
                return self.callee(to1, to2) and self.said(order1 == order2, "the order of the arguments")
            case hir.CallValue(_, _, order1), hir.CallValue(_, _, order2):
                return self.said(order1 == order2, "the order of the arguments")
            case (hir.Arith(op1), hir.Arith(op2)) | (hir.Compare(op1), hir.Compare(op2)):
                return self.said(op1 == op2, "an operator")  # (whether it overflows is found by the ranges, later)
            case hir.Chain(_, ops1), hir.Chain(_, ops2):
                return self.said(ops1 == ops2, "a chain's operators")
            case hir.BoolOp(_, and1), hir.BoolOp(_, and2):
                return self.said(and1 == and2, "and, or")
            case hir.Items(_, packed1, spread1), hir.Items(_, packed2, spread2):
                return self.said(packed1 == packed2 and spread1 == spread2, "a tuple")
            case hir.Format(_, parts1), hir.Format(_, parts2):
                return self.said(
                    len(parts1) == len(parts2) and all(same_part(x, y) for x, y in zip(parts1, parts2)), "a format"
                )
            case hir.UnionGet(_, n1), hir.UnionGet(_, n2):
                return self.said(n1 == n2, "a union's member")
            case hir.Test(kind1, _, n1, c3, f3, flag1), hir.Test(kind2, _, n2, c4, f4, flag2):
                fields = (f3 is None and f4 is None) or (f3 is not None and f4 is not None and f3 is f4)
                return self.said(kind1 == kind2 and n1 == n2 and flag1 == flag2 and fields, "a test") and self.cls(c3, c4)
            case hir.NarrowedAs(_, c1, at1, use1, name1), hir.NarrowedAs(_, c2, at2, use2, name2):
                return self.said(at1 == at2 and use1 == use2 and name1 == name2, "a narrowed read") and self.cls(c1, c2)
            case hir.NotNone(_, use1, name1), hir.NotNone(_, use2, name2):
                return self.said(use1 == use2 and name1 == name2, "a narrowed read")
            case (hir.Closure(f1), hir.Closure(f2)) | (hir.FuncRef(f1), hir.FuncRef(f2)):
                return self.func(f1, f2)
            case hir.GenericRef(f1, ts1), hir.GenericRef(f2, ts2):
                return self.func(f1, f2) and self.said(ts1 == ts2, "type arguments")
            case hir.BoundMethod(_, m3), hir.BoundMethod(_, m4):
                return self.meth(m3, m4)
            case hir.Operator(m3), hir.Operator(m4):
                return self.meth(m3, m4)
            case hir.Comp(body1, r1), hir.Comp(body2, r2):
                return self.block(body1, body2) and self.var(r1, r2)
            case (hir.Neg(), hir.Neg()) | (hir.Not(), hir.Not()) | (hir.IfExp(), hir.IfExp()) | (hir.Index(), hir.Index()):
                return True
            case (hir.ListLit(), hir.ListLit()) | (hir.ToFloat(), hir.ToFloat()) | (hir.Widen(), hir.Widen()):
                return True
            case hir.UnionCast(), hir.UnionCast():
                return True
            case _:
                return self.said(False, "the kind of expression")

    # -- statements --

    def block(self, a: list[Stmt], b: list[Stmt]) -> bool:
        return self.said(len(a) == len(b), "the number of statements") and all(self.stmt(x, y) for x, y in zip(a, b))

    def stmt(self, a: Stmt, b: Stmt) -> bool:
        if a is b:
            return True
        same = a.line == b.line and a.col == b.col
        same = same and self.exprs(hir.stmt_exprs(a), hir.stmt_exprs(b)) and self.parts(a.s, b.s)
        inside = hir.stmt_blocks(a)
        theirs = hir.stmt_blocks(b)
        same = same and len(inside) == len(theirs) and all(self.block(x, y) for x, y in zip(inside, theirs))
        return self.said(same, f"the statement at {b.line}:{b.col}")

    def parts(self, a: StmtDesc, b: StmtDesc) -> bool:
        """The statement itself, without its expressions and blocks."""
        match a, b:
            case hir.Assign(v1), hir.Assign(v2):
                return self.var(v1, v2)
            case hir.SetField(_, _, c1, f1), hir.SetField(_, _, c2, f2):
                return self.said(f1 is f2, f"field {f2.name}") and self.cls(c1, c2)
            case hir.AugLocal(v1, op1), hir.AugLocal(v2, op2):
                return self.said(op1 == op2, "an operator") and self.var(v1, v2)
            case hir.AugField(_, f1, op1, _, c1), hir.AugField(_, f2, op2, _, c2):
                return self.said(op1 == op2 and f1 is f2, "an operator") and self.cls(c1, c2)
            case hir.AugIndex(_, _, op1), hir.AugIndex(_, _, op2):
                return self.said(op1 == op2, "an operator")
            case hir.Unpack(vs1), hir.Unpack(vs2):
                return self.var_list(vs1, vs2)
            case hir.ForRange(v1, _, _, step1), hir.ForRange(v2, _, _, step2):
                return self.said(step1 == step2, "a step") and self.var(v1, v2)
            case (hir.ForList(v1), hir.ForList(v2)) | (hir.ForIter(v1), hir.ForIter(v2)):
                return self.var(v1, v2)
            case (hir.Raise(_, t1), hir.Raise(_, t2)) | (hir.Yield(_, t1), hir.Yield(_, t2)):
                return self.var(t1, t2)
            case (hir.YieldFrom(_, t1), hir.YieldFrom(_, t2)) | (hir.Await(_, t1), hir.Await(_, t2)):
                return self.var(t1, t2)
            case hir.Try(_, hs1), hir.Try(_, hs2):
                handlers = all(self.handler(h1, h2) for h1, h2 in zip(hs1, hs2))
                return self.said(len(hs1) == len(hs2), "the number of handlers") and handlers
            case hir.With(_, t1, enter1, exit1), hir.With(_, t2, enter2, exit2):
                return self.var(t1, t2) and self.meth(enter1, enter2) and self.meth(exit1, exit2)
            case hir.Simple(kind1), hir.Simple(kind2):
                return self.said(kind1 == kind2, f"a {kind2}")
            case hir.BaseInit(m1, _, order1), hir.BaseInit(m2, _, order2):
                return self.meth(m1, m2) and self.said(order1 == order2, "the order of the arguments")
            case (hir.SetIndex(), hir.SetIndex()) | (hir.ExprStmt(), hir.ExprStmt()) | (hir.If(), hir.If()):
                return True
            case (hir.While(), hir.While()) | (hir.Return(), hir.Return()):
                return True
            case _:
                return self.said(False, "the kind of statement")

    def handler(self, a: hir.Handler, b: hir.Handler) -> bool:
        same = len(a.classes) == len(b.classes) and all(c is d for c, d in zip(a.classes, b.classes))
        return self.said(same, "a handler's classes") and self.var(a.var, b.var) and self.var(a.unbind, b.unbind)


def same_part(a: hir.Part, b: hir.Part) -> bool:
    return a.text == b.text and a.digits == b.digits and (a.value is None) == (b.value is None)
