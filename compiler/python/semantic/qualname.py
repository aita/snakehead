# SPDX-License-Identifier: MIT
"""The __qualname__ of a module's nested functions (Hir.closure_qualnames): `outer.<locals>.inner`."""

from __future__ import annotations

from hir.hir import Assign, Closure, Expr, Module, Stmt, children, stmt_exprs, sub_blocks
from syntax.made import CLASS_ATTR, parts_of


LAMBDA_DEFAULT = "_dyn_default_"  # what the parameters of a lambda that holds another's defaults are named by (Hir.lambda_default)
OF_CLASS = "<class>"  # what the name of a function that makes a method starts with (Made.of_class)


def find_closures(body: list[Stmt], out: list[int]) -> None:
    """The closures a body makes, those in its comprehensions included."""
    for s in body:
        for x in stmt_exprs(s):
            in_expr(x, out)
        for b in sub_blocks(s):
            find_closures(b, out)


def in_expr(x: Expr, out: list[int]) -> None:
    match x.e:
        case Closure(f):
            out.append(f.index)
        case _:
            for y in children(x):
                in_expr(y, out)


def attribute_classes(body: list[Stmt], out: dict[int, str]) -> None:
    """The closures in the values of dynamic code's class attributes, by their classes."""
    for s in body:
        match s.s:
            case Assign(v):
                parts = parts_of(CLASS_ATTR, v.name)
                if len(parts) == 2:
                    made: list[int] = []
                    find_closures([s], made)
                    for i in made:
                        if i not in out:
                            out[i] = parts[0]
            case _:
                for b in sub_blocks(s):
                    attribute_classes(b, out)


def named(name: str, own: str | None) -> str:
    """A decorated function's own name, or the name it has here."""
    return name if own is None else own


def qualnames(m: Module, out: dict[int, str]) -> None:
    """Each closure's, by its index: of the first function that makes it."""
    inner = m.closures + m.method_closures
    makers: dict[int, int] = {}  # the closure that makes a closure
    outers: dict[int, str] = {}  # or the function or the method
    for f in inner:
        made: list[int] = []
        find_closures(f.body, made)
        for i in made:
            if i != f.index and i not in makers:
                makers[i] = f.index
    for body, name in [(f.body, named(f.name, f.traceback_name)) for f in m.funcs] + [
        (x.body, f"{c.name}.{named(x.name, x.traceback_name)}") for c in m.classes for x in c.methods
    ]:
        tops: list[int] = []
        find_closures(body, tops)
        for i in tops:
            if i not in outers:
                outers[i] = name
    for f, outer in zip(m.closures, m.closure_outers):
        if f.index not in outers:
            outers[f.index] = named(outer.name, outer.traceback_name)
    classes: dict[int, str] = {}
    if m.init is not None:
        attribute_classes(m.init.body, classes)
    holders = {f.index: True for f in inner if len(f.params) > 0 and f.params[0].name.startswith(LAMBDA_DEFAULT)}
    owns = {f.index: "<lambda>" if f.name == "lambda" else named(f.name, f.traceback_name) for f in inner}
    for f in inner:
        parts = [owns[f.index]]
        at = f.index
        while at in makers:
            at = makers[at]
            if at in holders:  # (a lambda inside the one that holds its defaults: that one's name)
                parts[-1] = owns[at]
            else:
                parts.append(owns[at])
        made_by = outers[at] if at in outers else "$init"
        if made_by.startswith(OF_CLASS):
            # a decorated method's, which a function of the module makes: by its class
            out[f.index] = made_by.removeprefix(OF_CLASS) + "." + ".<locals>.".join(reversed(parts))
            continue
        if made_by != "$init":  # (one made at the module's top, in no function: by its name alone)
            parts.append(made_by)
        # (or a class attribute's of dynamic code by its class)
        of_class = classes[at] + "." if (at not in outers or outers[at] == "$init") and at in classes else ""
        out[f.index] = of_class + ".<locals>.".join(reversed(parts))
