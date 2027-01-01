# snakehead: mode=python
# Positional sub-patterns of classes with a __match_args__ of their own.
class Node:
    __match_args__ = ("op", "args")
    def __init__(self, op, *args): self.op, self.args = op, args
class Sub(Node): pass
class Other(Node):
    __match_args__ = ("args",)
class Empty:
    __match_args__ = ("nope",)
def f(n):
    match n:
        case Other((x, *_)): return "other", x
        case Sub("s", (1, y)) | Sub("t", (y,)): return "sub", y
        case Node("neg", args=(Node(op),)): return "neg", op
        case Node(op, ()) if op != "z": return "leaf", op
        case Node(str() as s): return "node", s
        case Empty(_): return "no"
        case [Node("a"), Node(b)]: return "pair", b
        case _: return "none"
for n in [Other(1, 2, 3), Sub("s", 1, 2), Sub("t", 5), Node("neg", Node("q")), Node("k"), Node("z"), Empty(), [Node("a"), Node(7, 1)], 3, Node(3, 4)]: print(f(n), end=" ")
print()


class Expr:
    __match_args__ = ("op", "args")
    def __init__(self, op, *args): self.op, self.args = op, args
def ev(n, env={}):
    match n:
        case int() | float(): return n
        case str() if n in env: return env[n]
        case str(): raise NameError(n)
        case Expr("neg", (x,)): return -ev(x, env)
        case Expr("+" | "add", [a, *rest]): return sum((ev(r, env) for r in rest), ev(a, env))
        case Expr(op="let", args=(str(name), v, body)): return ev(body, {**env, name: ev(v, env)})
        case {"op": op, **rest}: return (op, rest)
        case [x, y]: return [ev(x, env), ev(y, env)]
        case None: return "none"
        case _: return f"? {n!r:.10}"
print(ev(Expr("+", 1, Expr("neg", 2), 3.5)), ev(Expr("let", "x", 5, Expr("add", "x", "x"))), ev({"op": 1, "z": 2}), ev((1, 2)), ev(None), ev(set()))
try: ev("q")
except NameError as e: print("name", e)
