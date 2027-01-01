# SPDX-License-Identifier: MIT
"""Random uses of functools.partial, functools.wraps and decorators in dynamic code, whose types the flow of types follows, against CPython.

    python tests/function_makers_random_test.py [--seeds A:B] [--cpp] [--keep DIR]

Functions, methods and classes whose arguments are given in part by partial(), by place and by name, once or twice over, and decorators with
and without wraps() and arguments, on functions and on methods, each used once or for several; called straight, through a parameter, a field, a
list, map() and sorted(key=), and looked into now and then (.func, .args, __name__; not __wrapped__, which a
function of dynamic code has not in every form of a decorator). Some are given values of several types
(semantic/dynamic.ml, function_makers). The register VM runs each; with --cpp the C++ path too.
"""

from __future__ import annotations

import random
import sys

from stored_methods_random_test import main

HEAD = '''# snakehead: dynamic
import functools
from functools import partial, wraps


def tries(what):
    try:
        return what()
    except (TypeError, AttributeError, ValueError) as e:
        return type(e).__name__


def call(f, *a):
    return f(*a)


def twice(f, x):
    return f(f(x))


class Holder:
    def __init__(self, f):
        self.f = f
        self.n = 2

    def run(self, x):
        return self.f(x)

    def scaled(self, k, x):
        return self.n * k + x


class Pair:
    def __init__(self, a, b=0):
        self.a = a
        self.b = b

    def __repr__(self):
        return f"Pair({self.a!r}, {self.b!r})"


'''
DECORATORS = {
    "plain": "def plain(f):\n    def w(x):\n        return f(x)\n    return w\n",
    "method": "def method(f):\n    def w(self, x):\n        return f(self, x)\n    return w\n",
    "log": "def log(f):\n    @WRAPS(f)\n    def w(*a, **k):\n        r = f(*a, **k)\n        return r\n    return w\n",
    "count": "def count(f):\n    @WRAPS(f)\n    def w(*a):\n        w.calls += 1\n        return f(*a)\n    w.calls = 0\n    return w\n",
    "text": "def text(f):\n    @WRAPS(f)\n    def w(*a, **k):\n        return str(f(*a, **k))\n    return w\n",
    "times": "def times(n):\n    def deco(f):\n        @WRAPS(f)\n        def w(*a):\n            r = None\n            for _ in range(n):\n                r = f(*a)\n"
             "            return r\n        return w\n    return deco\n",
    "same": "def same(f):\n    return f\n",
    "first": "def first(f):\n    @WRAPS(f)\n    def w(self, *a):\n        return self, f(self, *a)\n    return w\n",
}
NUMBERS = ["1", "2", "-3", "0", "10"]


def program(seed: int) -> str:
    r = random.Random(seed)
    wild = r.choice([0, 0, 0, 0.1, 0.3])

    def value() -> str:
        return r.choice(["1.5", "True", "'s'", "None", "[1]", "2 ** 70"]) if r.random() < wild else r.choice(NUMBERS)

    out = [HEAD]
    chosen = r.sample(list(DECORATORS), r.randint(1, 4))
    for d in chosen:
        out.append(DECORATORS[d].replace("WRAPS", r.choice(["wraps", "functools.wraps"])) + "\n\n")

    def decorated(own: bool) -> str:
        ds = [d for d in chosen if (d != "plain" if own else d not in ("method", "first"))]
        if not ds or r.random() < 0.4:
            return ""
        return "".join(f"@{d}{'(2)' if d == 'times' else ''}\n" for d in r.sample(ds, r.randint(1, min(2, len(ds)))))

    out.append(f"{decorated(False)}def one(x):\n    return x * 2\n\n\n")
    out.append(f"{decorated(False)}def other(x):\n    return {r.choice(['x + 1', 'x - 1', '(x, 1)', '[x]', 'x'])}\n\n\n")
    out.append("def two(a, b):\n    return a * 10 + b\n\n\ndef named(a, *, k=1, j=2):\n    return a, k, j\n\n\n")
    body = ["class C:\n    def __init__(self, n):\n        self.n = n\n\n    def __repr__(self):\n        return 'C'\n\n"]
    for name, text in (("go", "self.n = self.n + x\n        return self.n"), ("up", "return x * 3")):
        deco = "".join("    " + line + "\n" for line in decorated(True).splitlines())
        body.append(f"{deco}    def {name}(self, x):\n        {text}\n\n")
    out.append("".join(body) + f"\nc = C({value()})\nh = Holder(one)\n")
    p = r.choice(["partial", "functools.partial"])
    makers = [f"{p}(two, {value()})", f"{p}(two, b={value()})", f"{p}({p}(two, {value()}))", f"{p}(named, k={value()})", f"{p}(h.scaled, {value()})", f"{p}(Pair, {value()})",
              f"{p}(Pair, b={value()})", f"{p}(one)", f"{p}(other)", f"{p}(c.go)", f"{p}(lambda a, b: (a, b), {value()})", f"{p}(max, {value()})", f"{p}(int, base=8)", "one", "other", "c.up"]
    for i in range(r.randint(1, 4)):
        out.append(f"f{i} = {r.choice(makers)}\n")
        f = f"f{i}"
        uses = [f"print(tries(lambda: {f}({value()})))", f"print(tries(lambda: call({f}, {value()})))", f"print(tries(lambda: twice({f}, {value()})))",
                f"print(tries(lambda: Holder({f}).run({value()})))", f"print(tries(lambda: list(map({f}, [{value()}, {value()}]))))",
                f"print(tries(lambda: sorted([3, 1, 2], key={f})))", f"print(tries(lambda: [g({value()}) for g in [{f}, one]]))",
                f"print(tries(lambda: {f}()), callable({f}))", f"print(tries(lambda: {f}(1, 2)))"]
        if r.random() < 0.1:
            uses = [f"print(tries(lambda: {f}.args), tries(lambda: {f}.func({value()}, {value()})))", *uses[:2]]
        out += [u + "\n" for u in r.sample(uses, min(len(uses), r.randint(2, 4)))]
    uses = [f"print(tries(lambda: one({value()})))", f"print(tries(lambda: other({value()})))", f"print(tries(lambda: c.go({value()})) != 0, c.n)", f"print(tries(lambda: c.up({value()})) != 0)",
            f"a = tries(lambda: one({value()}))\nb = tries(lambda: other({value()}))\nprint(a, b)", "print(one.__name__, other.__name__)"]
    out += [u + "\n" for u in r.sample(uses, r.randint(2, len(uses)))]
    return "".join(out)


if __name__ == "__main__":
    sys.exit(main(program, __doc__))
