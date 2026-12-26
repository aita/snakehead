# snakehead: dynamic
# A small Lisp: a class below dict, functions of operator and lambdas with *args as values.
import collections, itertools, functools
def tokenize(s): return s.replace("(", " ( ").replace(")", " ) ").split()
def read(toks):
    t = toks.pop(0)
    if t == "(":
        l = []
        while toks[0] != ")": l.append(read(toks))
        toks.pop(0); return l
    try: return int(t)
    except ValueError: return str(t)
class Env(dict):
    def __init__(self, params=(), args=(), outer=None): self.update(zip(params, args)); self.outer = outer
    def find(self, k): return self if k in self else self.outer.find(k)
class Proc:
    def __init__(self, params, body, env): self.params, self.body, self.env = params, body, env
    def __call__(self, *args): return ev(self.body, Env(self.params, args, self.env))
import operator as op, math
genv = Env(); genv.update({"+": op.add, "-": op.sub, "*": op.mul, "<": op.lt, "=": op.eq, "list": lambda *x: list(x), "car": lambda x: x[0], "cdr": lambda x: x[1:], "pi": math.pi, "max": max, "len": len})
def ev(x, env=genv):
    if isinstance(x, str): return env.find(x)[x]
    if not isinstance(x, list): return x
    h, *args = x
    if h == "quote": return args[0]
    if h == "if": t, a, b = args; return ev(a if ev(t, env) else b, env)
    if h == "define": env[args[0]] = ev(args[1], env); return None
    if h == "lambda": return Proc(args[0], args[1], env)
    f = ev(h, env); return f(*[ev(a, env) for a in args])
for src in ["(define fact (lambda (n) (if (< n 2) 1 (* n (fact (- n 1))))))", "(fact 20)", "(define twice (lambda (f x) (f (f x))))", "(twice (lambda (x) (* x 3)) 7)", "(car (cdr (list 1 2 3)))", "(max 3 9 2)", "(quote (a b 3))"]:
    r = ev(read(tokenize(src)))
    if r is not None: print(r)
