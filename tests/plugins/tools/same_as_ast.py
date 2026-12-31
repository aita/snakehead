"""The tree that checks are given against CPython's ast of the same text: every node, its place and its attributes. (Under
CPython alone; tests/plugins_test.py makes it of the corpus.)"""
import ast
import math

from snakehead import plugin

OPS = {
    "And": "and", "Or": "or", "Add": "+", "Sub": "-", "Mult": "*", "MatMult": "@", "Div": "/", "Mod": "%", "Pow": "**", "LShift": "<<",
    "RShift": ">>", "BitOr": "|", "BitXor": "^", "BitAnd": "&", "FloorDiv": "//", "Invert": "~", "Not": "not", "UAdd": "+", "USub": "-",
    "Eq": "==", "NotEq": "!=", "Lt": "<", "LtE": "<=", "Gt": ">", "GtE": ">=", "Is": "is", "IsNot": "is not", "In": "in", "NotIn": "not in",
}
NAMES = {"Expr": "ExprStatement", "comprehension": "Comprehension", "keyword": "Keyword", "alias": "Alias", "withitem": "WithItem",
         "match_case": "MatchCase", "AsyncFunctionDef": "FunctionDef", "MatchSingleton": "MatchValue"}
KINDS = {int: "int", float: "float", complex: "complex", str: "str", bytes: "bytes", bool: "bool", type(None): "None", type(...): "..."}


class Different(Exception):
    pass


def expect(what, ours, theirs):
    if ours != theirs:
        raise Different(f"{what}: {ours!r}, and in ast {theirs!r}")


def same_all(ours, theirs, what):
    expect(f"{what}: how many", len(ours), len(theirs))
    for a, b in zip(ours, theirs):
        same(a, b)


def parameters(a):
    positional = [("positional", x) for x in a.posonlyargs] + [("any", x) for x in a.args]
    defaults = [None] * (len(positional) - len(a.defaults)) + a.defaults
    found = [(k, x, d) for (k, x), d in zip(positional, defaults)]
    found += [("*", a.vararg, None)] if a.vararg else []
    found += [("keyword", x, d) for x, d in zip(a.kwonlyargs, a.kw_defaults)]
    return found + ([("**", a.kwarg, None)] if a.kwarg else [])


def same_constant(a, value):
    kind = KINDS[type(value)]
    expect("a constant's kind", a.kind, kind)
    ours = a.value
    theirs = value.imag if kind == "complex" else None if kind == "..." else value
    expect("a constant", (type(ours), repr(ours)), (type(theirs), repr(theirs)))
    assert kind != "float" or math.copysign(1, ours) == 1


def same(a, b):
    if a is None or b is None:
        return expect("a missing part", a, b)
    name = type(b).__name__
    ours = type(a).__name__
    if isinstance(b, ast.Compare) and len(b.ops) > 1:
        expect("the class", ours, "Chain")
        same_all(a.operands, [b.left, *b.comparators], "operands")
        return expect("ops", a.ops, [OPS[type(o).__name__] for o in b.ops])
    expect("the class", ours, NAMES.get(name, name))
    # (what is in an f-string has places of its own in each version of CPython)
    if hasattr(b, "lineno") and not isinstance(b, (ast.FormattedValue, ast.JoinedStr)) and not getattr(a, "in_text", False):
        expect(f"the place of {ours}", (a.line, a.column, a.end_line, a.end_column), (b.lineno, b.col_offset, b.end_lineno, b.end_col_offset))
    for c in a.children():
        assert c.parent is a
        c.in_text = isinstance(b, (ast.JoinedStr, ast.FormattedValue)) or getattr(a, "in_text", False)
    if isinstance(b, ast.Constant):
        return same_constant(a, b.value)
    if isinstance(b, ast.MatchSingleton):
        return same_constant(a.value, b.value)
    if isinstance(b, (ast.FunctionDef, ast.AsyncFunctionDef)):
        expect("is_async", a.is_async, isinstance(b, ast.AsyncFunctionDef))
        same_all(a.decorators, b.decorator_list, "decorators")
        same(a.returns, b.returns)
    if isinstance(b, (ast.FunctionDef, ast.AsyncFunctionDef, ast.Lambda)):
        theirs = parameters(b.args)
        expect("the parameters", [(p.kind, p.name) for p in a.parameters], [(k, x.arg) for k, x, _ in theirs])
        for p, (_, x, d) in zip(a.parameters, theirs):
            same(p.annotation, x.annotation)
            same(p.default, d)
            expect("a parameter's place", (p.line, p.column, p.end_line, p.end_column), (x.lineno, x.col_offset, x.end_lineno, x.end_col_offset))
    for field, value in ast.iter_fields(b):
        if field in ("ctx", "type_comment", "type_params", "simple", "is_async", "kind", "args", "decorator_list", "returns") and not isinstance(b, ast.Call):
            continue
        if isinstance(b, ast.Compare) and field in ("ops", "comparators"):
            field, value = {"ops": ("op", b.ops[0]), "comparators": ("right", b.comparators[0])}[field]
        if isinstance(b, ast.ClassDef) and field == "decorator_list":
            field = "decorators"
        if isinstance(b, ast.ExceptHandler) and field == "type":
            field = "exception"
        got = getattr(a, field)
        if isinstance(b, ast.FormattedValue) and field == "conversion":
            value = chr(value) if value > 0 else ""
        if isinstance(value, (ast.operator, ast.unaryop, ast.boolop, ast.cmpop)):
            expect(field, got, OPS[type(value).__name__])
        elif isinstance(value, list) and all(isinstance(v, (ast.AST, type(None))) for v in value):
            same_all(got, value, field)
        elif isinstance(value, ast.AST):
            same(got, value)
        else:
            expect(field, got, value)


@plugin.check(tag="test.same-as-ast")
def same_as_ast(module, report):
    try:
        same_all(module.body, ast.parse(module.source).body, "the module")
    except Different as e:
        report(module, str(e), error=True)
    count = sum(1 for _ in module.walk(plugin.Node))
    typed = sum(1 for e in module.walk(plugin.Expression) if e.type is not None)
    print(f"{module.path}: {count} nodes, {typed} types")
