# SPDX-License-Identifier: MIT
"""Programs for tests/syntax_passes_test.py: what the rewrite of dynamic code looks at."""
from __future__ import annotations

BLOCKS = [
    "x = 1", "x = y = (a, [b, *c]) = z", "x += 1", "x: int = (y := 1)", "x: int", "x[0] = o.y = (n := 1)", "for x in y: print(x)", "for x, (y, *z), o.a in w:\n        for x in [x, y]: pass\n    else: q = 1", "for o.x in y: pass", "while (n := f()): m = n", "if (n := 1): m = 2\n    else: k = 3",
    "with a as b, c() as (d, *e), (f := g): h = 1", "try: x = 1\n    except E as e: y = 2\n    except F as g:\n        try: pass\n        except G as g: pass\n    else: z = 3\n    finally: w = 4", "import a.b, c as d\n    from e import f as g, h\n    a = d = g = h = i = 1", "global a, b\n    a = b = c = 1",
    "def g(): h = 1\n    g = 2\n    class C: k = 1\n    C = 3", "match (s := x):\n        case [t, u] if (v := 1): w = t\n        case _:\n            for r in q: pass", "return (n := 1)", "raise (n := 1) from (m := 2)", "assert (n := 1), (m := 2)", "del x", "(n, n) = 1, (n := 2)", "a = a = 1\n    a, b, a = c",
    *(f"y = {e}" for e in ("[(n := i) for i in x if (m := i)]", "{(k := i): (v := i) for i in (w := x)}", "lambda a=(n := 1): (m := 2)", "{**(n := x), (k := 1): (v := 2)}", "f((a := b), *(c := d), k=(e := g))", "x[(a := 1):(b := 2):(c := 3)]", "f'{(n := 1)!r:>{(w := 2)}}'", "(a := 1) if (b := 2) else (c := 3)", "(a := 1) < (b := 2)",
                                     "-(a := 1) + (b := 2)", "(o := p).q", "{(a := 1), (b := 2)}", "((a := 1) and (b := 2), [(c := 3)])", "list(i for i in x)")),
    "yield 1", "yield from x", "x = yield", "x = 1 + (yield)", "return", "return 1", "if x: return 1", "if x:\n        return 1\n    raise E", "if x: yield 1\n    return 2", "for i in x: return i\n    else: return 2", "while x: yield", "with x: yield", "try: pass\n    except E: yield\n    finally: pass", "match x:\n        case 1: return 1", "x: int = yield",
]
INITS = [
    "self.a = 1", "self.a = self.b = 1", "self.a, self.b = 1, 2\n        self.a = 3", "if x: self.a = 1\n        else: self.a = 2", "if x: self.a = 1", "if x: self.a = 1\n        self.a = 2", "if x: self.b = self.a = 1\n        else: self.b = 2\n        self.c = 1", "self.k = 1", "self.a: int = 1", "for self.a in x: self.b = 1\n        else: self.c = 1",
    "while x:\n            self.a = 1\n            self.a = 2\n        else: self.b = 1", "with x as self.a, y as (self.b, [*self.c]): self.d = 1", "try:\n            self.a = 1\n            self.b = 2\n        except E: self.a = 3\n        else: self.c = 1\n        finally: self.d = 1", "try: pass\n        except E: self.a = 1\n        except F: self.a = 1", "match x:\n            case 1: self.a = 1",
    "if x:\n            if y: self.a = 1\n            else: self.a = 1\n        else: self.z = self.b = self.a = 1", "self.a[0] = self.b.c = o.d = 1", "B.__init__(self, 1, k=2)\n        if x: B.__init__(self)\n        for i in x: B.__init__(self)\n        B.__init__(o)\n        B.__init__()\n        D.__init__(self)", "self.a = [i for i in x]\n        i = 1",
]
DYNAMIC = [
    *(f"def f(p, a: int, /, q=1, *r, s, t: int = 2, **u):\n    {b}\n" for b in BLOCKS), *(f"class C:\n    def m(self, p):\n        {b.replace(chr(10), chr(10) + '    ')}\n" for b in BLOCKS), *(f"if x:\n    {b}\n" for b in BLOCKS if "return" not in b and "yield" not in b and "global" not in b),
    *(f"class C({bases}):\n    k: int\n    def __init__(self, x):\n        {b}\n" for b in INITS for bases in ("", "B", "ValueError", "m.B, B", "object, B")),
    *(f"class C:\n    def {n}(self, x): return 1\ndef {n}(x): return 1\n" for n in ("__str__", "__format__", "__len__", "__eq__", "__float__", "__setitem__", "__call__", "__post_init__")),
    "class C:\n    def __format__(self, s, /): return ''\n    @staticmethod\n    def f(a, b): a = 1\n    @classmethod\n    def g(cls, a, /, b): pass\n    def h(): pass\n    def i(self, /, a, b): pass\n    def j(a: int, b: int) -> int: pass\n    class D(object):\n        def f(self, a): pass\n",
    "def f(*a: int, **k: int): a = k = 1\ndef g(*a, **k): a = k = 1\n", "def f(x) -> int:\n    def g(y):\n        def h(z): return z\n        return h\n    class C:\n        def m(self, a): return a\n    return g\n",
    "class C:\n    a = 1\n    b = a + a\n    c: int = a\n    d = lambda a: b\n    def f(self): return a\nclass D(C): a = 2\n", "class C:\n    x[0] = y = z = 1\n    w, v = 1, 2\n", *(f"class C({b}):\n    a = 1\n" for b in ("Enum", "enum.IntEnum", "Flag, X", "X", "f()")), *(f"class C:\n    {n} = None\n" for n in ("__hash__", "__doc__", "__x", "____", "x")),
    "class C:\n    __eq__ = 1\n    __hash__ = None\n", "if x:\n    class C:\n        a = 1\n", "'''doc'''\n'''more'''\nimport a\nx = 1\n", "import a\n'''doc'''\nfrom b import c\nx = 1\nimport d\n", "'''doc'''\nimport a\nfrom b import c\n", "from typing import Any\nfrom collections.abc import Iterator, Callable\nx = (i for i in y)\n",
    "from typing import Any as A\nfrom collections.abc import Iterator as I\ndef f(): yield 1\n", "from .typing import Any\n", "def f():\n    def g(): yield\n", "class C:\n    def g(self): yield\n", "def f() -> X: yield\n", "try: pass\nexcept E:\n    def f(): yield\n", "match x:\n    case 1:\n        def f(a): yield\n", "with x:\n    def f(a): yield\n",
    "def f(x=(i for i in y)): pass\n", "class C:\n    x: int = f(i for i in y)\n", "@f(i for i in y)\ndef g(): pass\n", "try: x\nfinally:\n    for i in y: (j for j in i)\n", "for i in x:\n    for i, j in y: k = i\n", "x: int = 1\nx = 2\n", "def f():\n    pass\nf = 1\n",
]
