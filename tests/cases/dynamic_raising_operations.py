# snakehead: dynamic
"""What a special method raises leaves the statement it is in, wherever the runtime calls it."""
class B:
    def __bool__(self): print("b"); raise ValueError("bool")
    def __len__(self): raise ValueError("len")
    def __eq__(self, o): raise ValueError("eq")
    def __hash__(self): return 1
    def __iter__(self): raise ValueError("iter")
    def __contains__(self, x): raise ValueError("contains")
    def __str__(self): raise ValueError("str")
    def __repr__(self): raise ValueError("repr")
    def __index__(self): raise ValueError("index")
    def __getitem__(self, i): raise ValueError("getitem")
    def __neg__(self): raise ValueError("neg")
    def __lt__(self, o): raise ValueError("lt")
    def __call__(self): raise ValueError("call")
    def __float__(self): raise ValueError("float")
def t(name, g, *a):
    try: r = g(*a)
    except Exception as e: print(name, type(e).__name__, e)
    else: print(name, "no error", type(r).__name__)
b = B()
def a1(x):
    if x: return 1
    raise KeyError("wrong")
def a2(x):
    if not x: raise KeyError("wrong")
    return 1
def a3(x, y): return x and y
def a4(x, y): return x or y
def a5(x): return 1 if x else 2
def a6(x):
    while x: return 3
    raise KeyError("wrong")
def a7(x):
    assert x, "wrong"
def a8(x): return [i for i in [1, 2] if x]
def a9(x): return bool(x)
def b1(x):
    if len(x) == 0: raise KeyError("wrong")
def b2(x, y):
    if x == y: raise KeyError("wrong")
    raise KeyError("wrong2")
def b3(x, y):
    if y in x: raise KeyError("wrong")
    raise KeyError("wrong2")
def b4(x):
    for i in x: raise KeyError("wrong")
    raise KeyError("wrong2")
def b5(x): return f"{x}" + "a"
def b6(x): return [1, 2][x]
def b7(x): return {x: 1, B(): 2}
def b8(x): return {x: 1}[B()]
def b9(x):
    print("before", x)
    raise KeyError("wrong")
def c1(x): return -x or 1
def c2(x): return sorted([x, B()])
def c3(x): return max(x, B())
def c4(x): return x() or 1
def c5(x): return float(x) + 1
def c6(x): return [1] == [x] or 5
def c7(x): return range(x)
def c8(x): return "a" * x
def c9(x): return x in [B()]
def d1(x): return any([x]) or all([x])
def d2(x, y):
    if (x and y) or y: raise KeyError("wrong")
    raise KeyError("wrong")
def d3(x): return not (x or 0)
def d4(x): return [1, 2, 3][x:]
def d5(x):
    match x:
        case 1: raise KeyError("wrong")
    raise KeyError("wrong2")
def d6(x):
    y = 5
    y = x if y > 3 and x else 0
    return y
for n, g in [("a1", a1), ("a2", a2), ("a5", a5), ("a6", a6), ("a7", a7), ("a8", a8), ("a9", a9), ("b1", b1), ("b4", b4), ("b5", b5), ("b6", b6), ("b7", b7), ("b8", b8), ("b9", b9), ("c1", c1), ("c2", c2), ("c3", c3), ("c4", c4), ("c5", c5), ("c6", c6), ("c7", c7), ("c8", c8), ("c9", c9), ("d1", d1), ("d3", d3), ("d4", d4), ("d5", d5), ("d6", d6)]: t(n, g, b)
for n, g in [("a3", a3), ("a4", a4), ("b2", b2), ("b3", b3), ("d2", d2)]: t(n, g, b, 1)
