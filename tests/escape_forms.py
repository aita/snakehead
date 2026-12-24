# SPDX-License-Identifier: MIT
"""The forms tests/escape_forms_test.py makes programs of: each way an object is handed to something.

A form is the text of a few definitions and of a function `use§(k)` that makes an object of a class
derived from N (or N itself) and hands it on. `§` is a suffix of the form's own; a line `@ x` is
what a callee does with x: `KEPT.append(x)` where it keeps it, `SEEN.append(x.n)` where it reads it. A form
with no `@` does one thing alone.
"""

HEAD = '''\
import bisect
import copy
import heapq
from collections import deque
from collections.abc import Callable, Generator, Iterator
from dataclasses import dataclass
from functools import reduce
from typing import Any, Protocol, Self, cast, overload


class N:
    def __init__(self, n: int) -> None:
        self.n = n


class Holder:
    def __init__(self) -> None:
        self.o: N | None = None


KEPT: list[N] = []
SEEN: list[int] = []
ANYS: list[Any] = []
HELD = Holder()
LAST: N | None = None


def fill(k: int) -> int:
    a = N(k * 7)
    b = N(k * 11)
    c = N(k * 13)
    return a.n + b.n + c.n


def show(tag: str) -> None:
    global LAST
    print(tag, [o.n for o in KEPT], SEEN, HELD.o.n if HELD.o is not None else None, LAST.n if LAST is not None else None)
    KEPT.clear()
    SEEN.clear()
    ANYS.clear()
    HELD.o = None
    LAST = None
'''


def method(sig: str, use: str, who: str = "self", ret: str = "return 1", body: str = "") -> str:
    """A form of a special method: `sig` in a class derived from N, `use` with b an object of it (and c another)."""
    return f'''
class C§(N):
    def {sig}:
        @ {who}
        {ret}
{body}

def use§(k: int) -> int:
    b = C§(k + 1)
    c = C§(k + 2)
    {use}
    return b.n + c.n
'''


def called(defs: str, use: str) -> str:
    """A form of a call: `use` with b an object."""
    return f'''
{defs}


def use§(k: int) -> int:
    b = N(k + 1)
    {use}
    return b.n
'''


def plain(use: str, ret: str = "int", last: str = "return b.n") -> str:
    """A form of the function's own."""
    return f'''
def use§(k: int) -> {ret}:
    b = N(k + 1)
    {use}
    {last}
'''


def keyed(use: str, special: str = "__hash__") -> str:
    """A form of a lookup by a key's own __hash__ and __eq__, one of which keeps its object: a class by
    itself (a family of N's would need them in N)."""
    keep = "        R§S.append(self)\n"
    return f'''
class R§:
    def __init__(self, n: int) -> None:
        self.n = n

    def __hash__(self) -> int:
{keep if special == "__hash__" else ""}        return 7

    def __eq__(self, o: object) -> bool:
{keep if special == "__eq__" else ""}        return isinstance(o, R§) and self.n == o.n


R§S: list[R§] = []


def use§(k: int) -> int:
    b = R§(k + 1)
    c = R§(k + 2)
    {use}
    return b.n + c.n


def after§() -> None:
    for o in R§S:
        SEEN.append(o.n)
'''


FORMS: dict[str, str] = {
    # -- the program's own callees
    "function": called("def f§(o: N) -> int:\n    @ o\n    return 1", "f§(b)"),
    "function_twice_removed": called("def g§(o: N) -> int:\n    @ o\n    return 1\n\n\ndef f§(o: N) -> int:\n    return g§(o)", "f§(b)"),
    "function_default": called("def f§(o: N, m: int = 3, p: N | None = None) -> int:\n    if p is not None:\n        @ p\n    return o.n + m", "f§(b, p=b)"),
    "function_optional": called("def f§(o: N | None) -> int:\n    if o is not None:\n        @ o\n    return 1", "f§(b)"),
    "function_union": called("def f§(o: N | int) -> int:\n    if isinstance(o, N):\n        @ o\n    return 1", "f§(b)"),
    "function_varargs": called("def f§(*os: N) -> int:\n    for o in os:\n        @ o\n    return 1", "f§(b, b)"),
    "function_star": called("def f§(*os: N) -> int:\n    for o in os:\n        @ o\n    return 1", "f§(*[b])"),
    "function_list": called("def f§(os: list[N]) -> int:\n    for o in os:\n        @ o\n    return 1", "f§([b])"),
    "function_tuple": called("def f§(os: tuple[N, int]) -> int:\n    @ os[0]\n    return 1", "f§((b, 1))"),
    "function_alias": called("def f§(o: N) -> int:\n    p = o\n    q = p\n    @ q\n    return 1", "f§(b)"),
    "function_generic": called("def f§[T: N](o: T) -> int:\n    @ o\n    return 1", "f§(b)"),
    "function_generic_list": called("def g§[T](o: T, to: list[T]) -> int:\n    to.append(o)\n    return 1\n\n\ndef f§(o: N) -> int:\n    xs: list[N] = []\n    g§(o, xs)\n    @ xs[0]\n    return 1", "f§(b)"),
    "function_protocol": "\nclass P§(Protocol):\n    def m(self) -> int: ...\n\n\nclass C§(N):\n    def m(self) -> int:\n        @ self\n        return 1\n\n\ndef f§(o: P§) -> int:\n    return o.m()\n\n\ndef use§(k: int) -> int:\n    b = C§(k + 1)\n    return f§(b)\n",
    "function_nested": called("", "def g(o: N) -> int:\n        @ o\n        return 1\n\n    g(b)"),
    "function_gives_back": "\ndef f§(o: N) -> N:\n    return o\n\n\ndef use§(k: int) -> int:\n    b = N(k + 1)\n    c = f§(b)\n    @ c\n    return c.n\n",
    "function_gives_part": "\nclass Pair§:\n    def __init__(self, o: N) -> None:\n        self.o = o\n\n\ndef f§(o: N) -> Pair§:\n    return Pair§(o)\n\n\ndef use§(k: int) -> int:\n    b = N(k + 1)\n    c = f§(b)\n    @ c.o\n    return c.o.n\n",
    "function_value": called("def g§(o: N) -> int:\n    @ o\n    return 1\n\n\ndef f§(g: Callable[[N], int], o: N) -> int:\n    return g(o)", "f§(g§, b)"),
    "function_recursive": called("def f§(o: N, m: int) -> int:\n    if m > 0:\n        return f§(o, m - 1)\n    @ o\n    return 1", "f§(b, 3)"),
    "lambda": called("def f§(g: Callable[[], int]) -> int:\n    return g()", "f§(lambda: b.n)"),
    "closure": called("", "def g() -> int:\n        @ b\n        return 1\n\n    g()"),
    "generator_argument": called("def g§(o: N) -> Iterator[int]:\n    @ o\n    yield o.n", "for x in g§(b):\n        SEEN.append(x)"),
    "generator_kept": called("GENS§: list[Iterator[int]] = []\n\n\ndef g§(o: N) -> Iterator[int]:\n    yield o.n\n    yield o.n + 1", "GENS§.append(g§(b))") + "\n\ndef after§() -> None:\n    for g in GENS§:\n        SEEN.append(next(g))\n",
    "method_self": method("m(self) -> int", "b.m()"),
    "method_other": method("m(self, o: N) -> int", "c.m(b)", "o"),
    "method_generic": method("m[T: N](self, o: T) -> int", "c.m(b)", "o"),
    "method_static": "\nclass C§(N):\n    @staticmethod\n    def m(o: N) -> int:\n        @ o\n        return 1\n\n\ndef use§(k: int) -> int:\n    b = N(k + 1)\n    return C§.m(b)\n",
    "method_class": "\nclass C§(N):\n    @classmethod\n    def m(cls, o: N) -> int:\n        @ o\n        return 1\n\n\ndef use§(k: int) -> int:\n    b = N(k + 1)\n    return C§.m(b)\n",
    "method_gives_self": "\nclass C§(N):\n    def m(self) -> Self:\n        return self\n\n\ndef use§(k: int) -> int:\n    b = C§(k + 1)\n    c = b.m()\n    @ c\n    return c.n\n",
    "method_override": "\nclass B§(N):\n    def m(self) -> int:\n        return self.n\n\n\nclass C§(B§):\n    def m(self) -> int:\n        @ self\n        return 1\n\n\ndef f§(o: B§) -> int:\n    return o.m()\n\n\ndef use§(k: int) -> int:\n    b = C§(k + 1)\n    return f§(b)\n",
    "method_super": "\nclass B§(N):\n    def m(self, o: N) -> int:\n        @ o\n        return self.n\n\n\nclass C§(B§):\n    def m(self, o: N) -> int:\n        return super().m(o)\n\n\ndef use§(k: int) -> int:\n    b = N(k + 1)\n    c = C§(k + 2)\n    return c.m(b)\n",
    "method_super_self": "\nclass B§(N):\n    def m(self) -> int:\n        @ self\n        return self.n\n\n\nclass C§(B§):\n    def m(self) -> int:\n        return super().m()\n\n\ndef use§(k: int) -> int:\n    b = C§(k + 1)\n    return b.m()\n",
    "method_bound": method("m(self) -> int", "f = b.m\n    f()"),
    "method_bound_passed": method("m(self) -> int", "call§(b.m)", body="\n\ndef call§(f: Callable[[], int]) -> int:\n    return f()\n"),
    "override_wider": '\nclass B§(N):\n    def m(self, o: N) -> int:\n        return o.n\n\n\nclass C§(B§):\n    def m(self, o: N, more: int = 4) -> int:\n        @ o\n        return more\n\n\ndef f§(x: B§, o: N) -> int:\n    return x.m(o)\n\n\ndef use§(k: int) -> int:\n    b = N(k + 1)\n    c = C§(k + 2)\n    SEEN.append(f§(c, b))\n    return b.n + c.n\n',
    "override_wider_self": '\nclass B§(N):\n    def m(self, o: N) -> int:\n        return o.n\n\n\nclass C§(B§):\n    def m(self, o: N, more: int = 4) -> int:\n        @ self\n        return more\n\n\ndef f§(x: B§, o: N) -> int:\n    return x.m(o)\n\n\ndef use§(k: int) -> int:\n    b = N(k + 1)\n    c = C§(k + 2)\n    SEEN.append(f§(c, b))\n    return b.n + c.n\n',
    "override_wider_own": '\nclass B§(N):\n    def m(self, o: N) -> int:\n        return o.n\n\n\nclass C§(B§):\n    def m(self, o: N, more: int = 4) -> int:\n        @ o\n        return more\n\n\ndef f§(x: B§, o: N) -> int:\n    return x.m(o)\n\n\ndef use§(k: int) -> int:\n    b = N(k + 1)\n    c = C§(k + 2)\n    SEEN.append(c.m(b, 5))\n    return b.n + c.n\n',
    "override_wider_below": '\nclass B§(N):\n    def m(self, o: N) -> int:\n        return o.n\n\n\nclass C§(B§):\n    def m(self, o: N, more: int = 4) -> int:\n        return more\n\n\nclass D§(C§):\n    def m(self, o: N, more: int = 6) -> int:\n        @ o\n        return more\n\n\ndef f§(x: B§, o: N) -> int:\n    return x.m(o)\n\n\ndef use§(k: int) -> int:\n    b = N(k + 1)\n    c = D§(k + 2)\n    SEEN.append(f§(c, b))\n    return b.n + c.n\n',
    "override_wider_twice": '\nclass B§(N):\n    def m(self, o: N) -> int:\n        return o.n\n\n\nclass C§(B§):\n    def m(self, o: N, more: int = 4) -> int:\n        return more\n\n\nclass D§(C§):\n    def m(self, o: N, more: int = 6, most: int = 7) -> int:\n        @ o\n        return more + most\n\n\ndef f§(x: B§, o: N) -> int:\n    return x.m(o)\n\n\ndef use§(k: int) -> int:\n    b = N(k + 1)\n    c = D§(k + 2)\n    SEEN.append(f§(c, b))\n    return b.n + c.n\n',
    "override_wider_super": '\nclass B§(N):\n    def m(self, o: N) -> int:\n        @ o\n        return 1\n\n\nclass C§(B§):\n    def m(self, o: N, more: int = 4) -> int:\n        return super().m(o) + more\n\n\ndef f§(x: B§, o: N) -> int:\n    return x.m(o)\n\n\ndef use§(k: int) -> int:\n    b = N(k + 1)\n    c = C§(k + 2)\n    SEEN.append(f§(c, b))\n    return b.n + c.n\n',
    "override_wider_parameter": '\nclass B§(N):\n    def m(self, o: N) -> int:\n        return o.n\n\n\nclass C§(B§):\n    def m(self, o: N | None) -> int:\n        if o is not None:\n            @ o\n        return 1\n\n\ndef f§(x: B§, o: N) -> int:\n    return x.m(o)\n\n\ndef use§(k: int) -> int:\n    b = N(k + 1)\n    c = C§(k + 2)\n    SEEN.append(f§(c, b))\n    return b.n + c.n\n',
    "override_wider_bound": '\nclass B§(N):\n    def m(self, o: N) -> int:\n        return o.n\n\n\nclass C§(B§):\n    def m(self, o: N, more: int = 4) -> int:\n        @ o\n        return more\n\n\ndef f§(x: B§, o: N) -> int:\n    return x.m(o)\n\n\ndef use§(k: int) -> int:\n    b = N(k + 1)\n    c = C§(k + 2)\n    g = c.m\n    SEEN.append(g(b, 1))\n    return b.n + c.n\n',
    "override_narrower_result": '\nclass B§(N):\n    def m(self, o: N) -> N:\n        return N(1)\n\n\nclass C§(B§):\n    def m(self, o: N) -> C§:\n        @ o\n        return self\n\n\ndef f§(x: B§, o: N) -> N:\n    return x.m(o)\n\n\ndef use§(k: int) -> int:\n    b = N(k + 1)\n    c = C§(k + 2)\n    SEEN.append(f§(c, b).n)\n    return b.n + c.n\n',
    "override_gives_self": '\nclass B§(N):\n    def m(self, o: N) -> N:\n        return N(o.n)\n\n\nclass C§(B§):\n    def m(self, o: N) -> C§:\n        return self\n\n\ndef f§(x: B§, o: N) -> N:\n    return x.m(o)\n\n\ndef use§(k: int) -> int:\n    b = N(k + 1)\n    c = C§(k + 2)\n    d = f§(c, b)\n    @ d\n    return b.n + c.n\n',
    "override_operator": '\nclass B§(N):\n    def __add__(self, o: N) -> N:\n        return N(1)\n\n\nclass C§(B§):\n    def __add__(self, o: N) -> C§:\n        @ o\n        return self\n\n\ndef f§(x: B§, o: N) -> N:\n    return x + o\n\n\ndef use§(k: int) -> int:\n    b = N(k + 1)\n    c = C§(k + 2)\n    SEEN.append(f§(c, b).n)\n    return b.n + c.n\n',
    "property": "\nclass C§(N):\n    @property\n    def p(self) -> int:\n        @ self\n        return 1\n\n\ndef use§(k: int) -> int:\n    b = C§(k + 1)\n    return b.p\n",
    "constructor": called("class C§:\n    def __init__(self, o: N) -> None:\n        @ o\n        self.m = o.n", "c = C§(b)\n    SEEN.append(c.m)"),
    "constructor_self": "\nclass C§(N):\n    def __init__(self, n: int) -> None:\n        super().__init__(n)\n        @ self\n\n\ndef use§(k: int) -> int:\n    b = C§(k + 1)\n    return b.n\n",
    "constructor_field": called("class C§:\n    def __init__(self, o: N) -> None:\n        self.o = o", "c = C§(b)\n    @ c.o"),
    "constructor_base": "\nclass B§:\n    def __init__(self, o: N) -> None:\n        @ o\n        self.m = o.n\n\n\nclass C§(B§):\n    def __init__(self, o: N) -> None:\n        super().__init__(o)\n\n\ndef use§(k: int) -> int:\n    b = N(k + 1)\n    c = C§(b)\n    return c.m\n",
    "constructor_base_self": "\nclass B§(N):\n    def __init__(self, n: int) -> None:\n        super().__init__(n)\n        @ self\n\n\nclass C§(B§):\n    def __init__(self, n: int) -> None:\n        super().__init__(n)\n\n\ndef use§(k: int) -> int:\n    b = C§(k + 1)\n    return b.n\n",
    "dataclass_field": called("@dataclass\nclass C§:\n    o: N", "c = C§(b)\n    @ c.o"),
    "dataclass_post_init": "\n@dataclass\nclass C§:\n    o: N\n\n    def __post_init__(self) -> None:\n        @ self.o\n\n\ndef use§(k: int) -> int:\n    b = N(k + 1)\n    c = C§(b)\n    return c.o.n\n",
    "value_field": called("@dataclass(frozen=True)\nclass C§:\n    o: N", "c = C§(b)\n    @ c.o"),
    # -- the operators of a class, of either operand
    "add_left": method("__add__(self, o: N) -> int", "SEEN.append(b + c)"),
    "add_right": method("__add__(self, o: N) -> int", "SEEN.append(c + b)", "o"),
    "add_gives_back": "\nclass C§(N):\n    def __add__(self, o: N) -> N:\n        return o\n\n\ndef use§(k: int) -> int:\n    b = N(k + 1)\n    c = C§(k + 2)\n    d = c + b\n    @ d\n    return d.n\n",
    "add_reflected": method("__radd__(self, o: int) -> int", "SEEN.append(1 + b)"),
    "add_in_place": method("__iadd__(self, o: N) -> Self", "c += b", "o", "return self"),
    "add_in_place_self": method("__iadd__(self, o: int) -> Self", "b += 1", "self", "return self"),
    "value_add": called("@dataclass(frozen=True)\nclass V§:\n    x: int\n\n    def __add__(self, o: N) -> int:\n        @ o\n        return 1", "SEEN.append(V§(k) + b)"),
    "value_add_gives_back": "\n@dataclass(frozen=True)\nclass V§:\n    x: int\n\n    def __sub__(self, o: N) -> N:\n        return o\n\n\ndef use§(k: int) -> int:\n    b = N(k + 1)\n    d = V§(k) - b\n    @ d\n    return d.n\n",
    "value_method": called("@dataclass(frozen=True)\nclass V§:\n    x: int\n\n    def m(self, o: N) -> int:\n        @ o\n        return 1", "SEEN.append(V§(k).m(b))"),
    "value_equal": called("@dataclass(frozen=True)\nclass V§:\n    x: int\n\n    def __eq__(self, o: object) -> bool:\n        if isinstance(o, N):\n            @ o\n        return True", "SEEN.append(1 if V§(k) == b else 2)"),
    "sub_reflected_self": '\nclass A§(N):\n    def __sub__(self, o: N) -> int:\n        return NotImplemented\n\n\nclass C§(N):\n    def __rsub__(self, o: N) -> int:\n        @ self\n        return 1\n\n\ndef use§(k: int) -> int:\n    b = A§(k + 1)\n    c = C§(k + 2)\n    SEEN.append(b - c)\n    return b.n + c.n\n',
    "sub_reflected_other": '\nclass A§(N):\n    def __sub__(self, o: N) -> int:\n        return NotImplemented\n\n\nclass C§(N):\n    def __rsub__(self, o: N) -> int:\n        @ o\n        return 1\n\n\ndef use§(k: int) -> int:\n    b = A§(k + 1)\n    c = C§(k + 2)\n    SEEN.append(b - c)\n    return b.n + c.n\n',
    "sub_reflected_only": '\nclass A§(N):\n    pass\n\n\nclass C§(N):\n    def __rsub__(self, o: N) -> int:\n        @ o\n        return 1\n\n\ndef use§(k: int) -> int:\n    b = A§(k + 1)\n    c = C§(k + 2)\n    SEEN.append(b - c)\n    return b.n + c.n\n',
    "sub_refused_keeps": '\nclass A§(N):\n    def __sub__(self, o: N) -> int:\n        @ o\n        return NotImplemented\n\n\nclass C§(N):\n    def __rsub__(self, o: N) -> int:\n        return 1\n\n\ndef use§(k: int) -> int:\n    b = A§(k + 1)\n    c = C§(k + 2)\n    SEEN.append(b - c)\n    return b.n + c.n\n',
    "sub_in_place_reflected": '\nclass C§(N):\n    def __rsub__(self, o: int) -> int:\n        @ self\n        return o\n\n\ndef use§(k: int) -> int:\n    b = C§(k + 1)\n    x = 5\n    x -= b\n    return b.n + x\n',
    "alias_reflected": '\nclass C§(N):\n    def __mul__(self, o: int) -> int:\n        @ self\n        return o\n\n    __rmul__ = __mul__\n\n\ndef use§(k: int) -> int:\n    b = C§(k + 1)\n    return 3 * b\n',
    "greater_reflected": '\nclass A§(N):\n    pass\n\n\nclass C§(N):\n    def __gt__(self, o: N) -> bool:\n        @ o\n        return True\n\n\ndef use§(k: int) -> int:\n    b = A§(k + 1)\n    c = C§(k + 2)\n    SEEN.append(1 if b < c else 2)\n    return b.n + c.n\n',
    "equal_refused": '\nclass A§(N):\n    def __eq__(self, o: object) -> bool:\n        return NotImplemented\n\n\nclass C§(N):\n    def __eq__(self, o: object) -> bool:\n        if not isinstance(o, (A§, C§)):\n            return NotImplemented\n        @ o\n        return True\n\n\ndef use§(k: int) -> int:\n    b = A§(k + 1)\n    c = C§(k + 2)\n    SEEN.append(1 if b == c else 2)\n    return b.n + c.n\n',
    "equal_declined_base_self": '\nclass B§(N):\n    def __eq__(self, o: object) -> bool:\n        if not isinstance(o, B§):\n            return NotImplemented\n        @ self\n        return True\n\n\nclass C§(B§):\n    def __eq__(self, o: object) -> bool:\n        if not isinstance(o, C§):\n            return NotImplemented\n        return True\n\n\ndef f§(x: B§, y: B§) -> int:\n    return 1 if x == y else 2\n\n\ndef use§(k: int) -> int:\n    b = B§(k + 1)\n    c = C§(k + 2)\n    SEEN.append(f§(b, c))\n    SEEN.append(f§(c, b))\n    return b.n + c.n\n',
    "equal_declined_base_other": '\nclass B§(N):\n    def __eq__(self, o: object) -> bool:\n        if not isinstance(o, B§):\n            return NotImplemented\n        @ o\n        return True\n\n\nclass C§(B§):\n    def __eq__(self, o: object) -> bool:\n        if not isinstance(o, C§):\n            return NotImplemented\n        return True\n\n\ndef f§(x: B§, y: B§) -> int:\n    return 1 if x == y else 2\n\n\ndef use§(k: int) -> int:\n    b = B§(k + 1)\n    c = C§(k + 2)\n    SEEN.append(f§(b, c))\n    SEEN.append(f§(c, b))\n    return b.n + c.n\n',
    "equal_declined_reflected": '\nclass C§(N):\n    def __eq__(self, o: object) -> bool:\n        if not isinstance(o, C§) or self.n % 2 == 0:\n            return NotImplemented\n        @ self\n        return True\n\n\ndef use§(k: int) -> int:\n    b = C§(k)\n    c = C§(k + 1)\n    SEEN.append(1 if b == c else 2)\n    return b.n + c.n\n',
    "equal_declined_reflected_other": '\nclass C§(N):\n    def __eq__(self, o: object) -> bool:\n        if not isinstance(o, C§) or self.n % 2 == 0:\n            return NotImplemented\n        @ o\n        return True\n\n\ndef use§(k: int) -> int:\n    b = C§(k)\n    c = C§(k + 1)\n    SEEN.append(1 if b == c else 2)\n    return b.n + c.n\n',
    "less_subclass_first": '\nclass B§(N):\n    def __lt__(self, o: "B§") -> bool:\n        return self.n < o.n\n\n    def __gt__(self, o: "B§") -> bool:\n        return self.n > o.n\n\n\nclass C§(B§):\n    def __gt__(self, o: "B§") -> bool:\n        @ self\n        return True\n\n\ndef f§(x: B§, y: B§) -> int:\n    return 1 if x < y else 2\n\n\ndef use§(k: int) -> int:\n    b = B§(k + 1)\n    c = C§(k + 2)\n    return f§(b, c)\n',
    "less_subclass_first_other": '\nclass B§(N):\n    def __lt__(self, o: "B§") -> bool:\n        return self.n < o.n\n\n    def __gt__(self, o: "B§") -> bool:\n        return self.n > o.n\n\n\nclass C§(B§):\n    def __gt__(self, o: "B§") -> bool:\n        @ o\n        return True\n\n\ndef f§(x: B§, y: B§) -> int:\n    return 1 if x < y else 2\n\n\ndef use§(k: int) -> int:\n    b = B§(k + 1)\n    c = C§(k + 2)\n    return f§(b, c)\n',
    "less_sorted_family": '\nclass B§(N):\n    def __lt__(self, o: "B§") -> bool:\n        return self.n < o.n\n\n    def __gt__(self, o: "B§") -> bool:\n        return self.n > o.n\n\n\nclass C§(B§):\n    def __gt__(self, o: "B§") -> bool:\n        @ self\n        return True\n\n\ndef use§(k: int) -> int:\n    b = B§(k + 1)\n    c = C§(k + 2)\n    xs: list[B§] = [b, c]\n    xs.sort()\n    return xs[0].n\n',
    "equal_optional": '\nclass C§(N):\n    def __eq__(self, o: object) -> bool:\n        if not isinstance(o, C§):\n            return NotImplemented\n        @ self\n        return False\n\n\ndef use§(k: int) -> int:\n    b = C§(k + 1)\n    c: C§ | None = b if k > 0 else None\n    SEEN.append(1 if c == C§(k) else 2)\n    return b.n\n',
    "value_floordiv": '\n@dataclass(frozen=True)\nclass V§:\n    x: int\n\n    def __floordiv__(self, o: N) -> int:\n        @ o\n        return 1\n\n\ndef use§(k: int) -> int:\n    b = N(k + 1)\n    return V§(k) // b\n',
    "value_mod": '\n@dataclass(frozen=True)\nclass V§:\n    x: int\n\n    def __mod__(self, o: N) -> int:\n        @ o\n        return 1\n\n\ndef use§(k: int) -> int:\n    b = N(k + 1)\n    return V§(k) % b\n',
    "value_pow": '\n@dataclass(frozen=True)\nclass V§:\n    x: int\n\n    def __pow__(self, o: N) -> int:\n        @ o\n        return 1\n\n\ndef use§(k: int) -> int:\n    b = N(k + 1)\n    return V§(k) ** b\n',
    "value_matmul": '\n@dataclass(frozen=True)\nclass V§:\n    x: int\n\n    def __matmul__(self, o: N) -> int:\n        @ o\n        return 1\n\n\ndef use§(k: int) -> int:\n    b = N(k + 1)\n    return V§(k) @b\n',
    "value_and": '\n@dataclass(frozen=True)\nclass V§:\n    x: int\n\n    def __and__(self, o: N) -> int:\n        @ o\n        return 1\n\n\ndef use§(k: int) -> int:\n    b = N(k + 1)\n    return V§(k) & b\n',
    "value_lshift": '\n@dataclass(frozen=True)\nclass V§:\n    x: int\n\n    def __lshift__(self, o: N) -> int:\n        @ o\n        return 1\n\n\ndef use§(k: int) -> int:\n    b = N(k + 1)\n    return V§(k) << b\n',
    "value_reflected": '\n@dataclass(frozen=True)\nclass V§:\n    x: int\n\n    def __rsub__(self, o: N) -> int:\n        @ o\n        return 1\n\n\ndef use§(k: int) -> int:\n    b = N(k + 1)\n    return b - V§(k)\n',
    "negate": method("__neg__(self) -> int", "SEEN.append(-b)"),
    "invert": method("__invert__(self) -> int", "SEEN.append(~b)"),
    "absolute": method("__abs__(self) -> int", "SEEN.append(abs(b))"),
    "round": method("__round__(self) -> int", "SEEN.append(round(b))"),
    "to_int": method("__int__(self) -> int", "SEEN.append(int(b))"),
    "to_float": method("__float__(self) -> float", "SEEN.append(int(float(b)))", ret="return 1.5"),
    "divide_modulo": method("__divmod__(self, o: N) -> tuple[int, int]", "SEEN.append(divmod(c, b)[0])", "o", "return 1, 2"),
    "overloaded": "\nclass C§(N):\n    @overload\n    def m(self, o: N) -> int: ...\n    @overload\n    def m(self, o: int) -> str: ...\n    def m(self, o: N | int) -> int | str:\n        if isinstance(o, N):\n            @ o\n            return 1\n        return \"s\"\n\n\ndef use§(k: int) -> int:\n    b = N(k + 1)\n    c = C§(k + 2)\n    return c.m(b)\n",
    "less_left": method("__lt__(self, o: N) -> bool", "SEEN.append(1 if b < c else 2)", ret="return True"),
    "less_right": method("__lt__(self, o: N) -> bool", "SEEN.append(1 if c < b else 2)", "o", "return True"),
    "less_chain": method("__lt__(self, o: N) -> bool", "SEEN.append(1 if c < b < c else 2)", ret="return True"),
    "equal_left": method("__eq__(self, o: object) -> bool", "SEEN.append(1 if b == c else 2)", ret="return False"),
    "equal_right": method("__eq__(self, o: object) -> bool", "SEEN.append(1 if c == b else 2)", "o", "return False", "").replace("        @ o\n", "        if isinstance(o, N):\n            @ o\n"),
    "not_equal": method("__ne__(self, o: object) -> bool", "SEEN.append(1 if b != c else 2)", ret="return False"),
    "equal_chain": method("__eq__(self, o: object) -> bool", "SEEN.append(1 if c == b == c else 2)", ret="return True"),
    "in_list": method("__eq__(self, o: object) -> bool", "SEEN.append(1 if b in [c] else 2)", ret="return False"),
    "list_index": method("__eq__(self, o: object) -> bool", "SEEN.append([c, c].count(b))", ret="return False"),
    "in_own": method("__contains__(self, o: int) -> bool", "SEEN.append(1 if 3 in b else 2)", ret="return False"),
    "in_own_right": method("__contains__(self, o: N) -> bool", "SEEN.append(1 if b in c else 2)", "o", "return False"),
    "hash": method("__hash__(self) -> int", "SEEN.append(hash(b))"),
    "dict_lookup": keyed("d: dict[R§, int] = {}\n    SEEN.append(d.get(b, 5))"),
    "dict_index": keyed("d = {c: 1}\n    try:\n        SEEN.append(d[b])\n    except KeyError:\n        pass"),
    "dict_add_to": keyed("d = {c: 1}\n    d[b] = 1\n    d[b] += 1"),
    "dict_delete": keyed("d = {c: 1, b: 2}\n    del d[b]\n    SEEN.append(len(d))"),
    "dict_pop": keyed("d = {c: 1}\n    SEEN.append(d.pop(b, 4))"),
    "set_add_discard": keyed("s = {c}\n    s.add(b)\n    s.discard(b)\n    SEEN.append(len(s))"),
    "key_error": keyed("d = {c: 1}\n    try:\n        del d[b]\n    except KeyError as e:\n        SEEN.append(len(e.args))", ""),
    "dict_in": keyed("d = {c: 1}\n    SEEN.append(1 if b in d else 2)", "__eq__"),
    "set_in": keyed("s = {c}\n    SEEN.append(1 if b in s else 2)"),
    "set_in_equal": keyed("s = {c}\n    SEEN.append(1 if b in s else 2)", "__eq__"),
    "list_in": keyed("SEEN.append(1 if b in [c] else 2)", "__eq__"),
    "list_in_other": keyed("SEEN.append(1 if c in [b] else 2)", "__eq__"),
    "tuple_equal": keyed("SEEN.append(1 if (b, 1) == (c, 1) else 2)", "__eq__"),
    "list_equal": keyed("SEEN.append(1 if [c] == [b] else 2)", "__eq__"),
    "chain_equal": keyed("SEEN.append(1 if b == c == b else 2)", "__eq__"),
    "unequal": keyed("SEEN.append(1 if b != c else 2)", "__eq__"),
    "length": method("__len__(self) -> int", "SEEN.append(len(b))"),
    "truth": method("__bool__(self) -> bool", "SEEN.append(1 if b else 2)", ret="return True"),
    "truth_not": method("__bool__(self) -> bool", "SEEN.append(1 if not b else 2)", ret="return True"),
    "truth_and": method("__bool__(self) -> bool", "SEEN.append(1 if b and c else 2)", ret="return True"),
    "truth_by_length": method("__len__(self) -> int", "while b:\n        break"),
    "get_item": method("__getitem__(self, i: int) -> int", "SEEN.append(b[2])"),
    "get_item_key": method("__getitem__(self, i: N) -> int", "SEEN.append(c[b])", "i"),
    "set_item": method("__setitem__(self, i: int, x: int) -> None", "b[2] = 3", ret="self.n += 0"),
    "set_item_value": method("__setitem__(self, i: int, x: N) -> None", "c[2] = b", "x", "self.n += 0"),
    "delete_item": method("__delitem__(self, i: int) -> None", "del b[2]", ret="self.n += 0"),
    "call_own": method("__call__(self, i: int) -> int", "SEEN.append(b(2))"),
    "call_own_argument": method("__call__(self, o: N) -> int", "SEEN.append(c(b))", "o"),
    "iterate": method("__iter__(self) -> Iterator[int]", "for x in b:\n        SEEN.append(x)", ret="return iter([1, 2])"),
    "with_enter": method("__enter__(self) -> int", "with b as x:\n        SEEN.append(x)", body="\n    def __exit__(self, t: object, v: object, tb: object) -> None:\n        pass\n"),
    "with_exit": "\nclass C§(N):\n    def __enter__(self) -> int:\n        return 1\n\n    def __exit__(self, t: object, v: object, tb: object) -> None:\n        @ self\n\n\ndef use§(k: int) -> int:\n    b = C§(k + 1)\n    with b as x:\n        SEEN.append(x)\n    return b.n\n",
    "with_as": "\nclass C§(N):\n    def __enter__(self) -> Self:\n        return self\n\n    def __exit__(self, t: object, v: object, tb: object) -> None:\n        pass\n\n\ndef use§(k: int) -> int:\n    b = C§(k + 1)\n    with b as x:\n        @ x\n    return b.n\n",
    # -- its text
    "text_str": method("__str__(self) -> str", "SEEN.append(len(str(b)))", ret='return "s"'),
    "text_repr": method("__repr__(self) -> str", "SEEN.append(len(repr(b)))", ret='return "r"'),
    "text_repr_by_str": method("__repr__(self) -> str", "SEEN.append(len(str(b)))", ret='return "r"'),
    "text_format": method("__repr__(self) -> str", 'SEEN.append(len(f"{b}"))', ret='return "r"'),
    "text_format_optional": method("__repr__(self) -> str", 'x: N | None = b if k >= 0 else None\n    SEEN.append(len(f"{x}"))', ret='return "r"'),
    "text_format_union": method("__repr__(self) -> str", 'x: C§ | int = b if k >= 0 else 1\n    SEEN.append(len(f"{x}"))', ret='return "r"'),
    "text_format_any": method("__repr__(self) -> str", 'x: Any = b\n    SEEN.append(len(f"{x}"))', ret='return "r"'),
    "any_equal": method("__eq__(self, o: object) -> bool", "x: Any = b\n    y: Any = c\n    SEEN.append(1 if x == y else 2)", ret="return False"),
    "text_format_own": method("__format__(self, spec: str) -> str", 'SEEN.append(len(f"{b:x}"))', ret='return "f"'),
    "text_format_repr": method("__repr__(self) -> str", 'SEEN.append(len(f"{b!r}"))', ret='return "r"'),
    "text_print": method("__str__(self) -> str", "print(b)", ret='return "p"'),
    "text_percent": method("__str__(self) -> str", 'SEEN.append(len("%s" % b))', ret='return "s"'),
    "text_in_list": method("__repr__(self) -> str", "SEEN.append(len(str([b, c])))", ret='return "r"'),
    "text_in_dataclass": method("__repr__(self) -> str", "SEEN.append(len(str(D§(b))))", ret='return "r"', body="\n\n@dataclass\nclass D§:\n    o: N\n"),
    # -- built-ins that hand it back or on
    "sorted_key": called("def key§(o: N) -> int:\n    @ o\n    return o.n", "SEEN.append(sorted([b, b], key=key§)[0].n)"),
    "sorted_less": method("__lt__(self, o: N) -> bool", "SEEN.append(sorted([b, c])[0].n)", ret="return False"),
    "maximum": method("__lt__(self, o: N) -> bool", "SEEN.append(min(b, c).n)", ret="return self.n < o.n", body="\n    def __gt__(self, o: N) -> bool:\n        return self.n > o.n\n"),
    "sort_less": method("__lt__(self, o: N) -> bool", "xs = [b, c]\n    xs.sort()\n    SEEN.append(xs[0].n)", "o", "return False"),
    "heap_less": method("__lt__(self, o: N) -> bool", "xs: list[C§] = []\n    heapq.heappush(xs, b)\n    heapq.heappush(xs, c)\n    SEEN.append(xs[0].n)", ret="return False"),
    "bisect_less": method("__lt__(self, o: N) -> bool", "SEEN.append(bisect.bisect_left([c], b))", "o", "return False"),
    "maximum_greater": method("__gt__(self, o: N) -> bool", "SEEN.append(max(b, c).n)", "o", "return False"),
    "or_value": "\nclass M§:\n    def __init__(self, n: int) -> None:\n        self.n = n\n\n\nMS§: list[M§] = []\n\n\ndef use§(k: int) -> int:\n    b = M§(k + 1)\n    m: M§ | None = None if k > 0 else M§(1)\n    x = m or b\n    MS§.append(x)\n    return b.n\n\n\ndef after§() -> None:\n    for x in MS§:\n        SEEN.append(x.n)\n",
    "or_value_read": "\nclass M§:\n    def __init__(self, n: int) -> None:\n        self.n = n\n\n\ndef use§(k: int) -> int:\n    b = M§(k + 1)\n    m: M§ | None = None if k > 0 else M§(1)\n    x = m or b\n    return x.n\n",
    "protocol_narrowed": "\nclass P§(Protocol):\n    def m(self) -> int: ...\n\n\nclass C§(N):\n    def m(self) -> int:\n        return 1\n\n\ndef f§(o: P§) -> int:\n    if isinstance(o, C§):\n        @ o\n    return o.m()\n\n\ndef use§(k: int) -> int:\n    b = C§(k + 1)\n    return f§(b)\n",
    "map_function": called("def g§(o: N) -> int:\n    @ o\n    return o.n", "for x in map(g§, [b]):\n        SEEN.append(x)"),
    "zip_items": plain("for x, y in zip([b], [1]):\n        @ x"),
    "enumerate_items": plain("for i, x in enumerate([b]):\n        @ x"),
    "any_kept": plain("ANYS.append(b)\n    x: Any = b\n    if isinstance(x, N):\n        @ x"),
    "any_read": plain("x: Any = b\n    if isinstance(x, N):\n        @ x"),
    "list_append": plain("xs: list[N] = []\n    xs.append(b)\n    @ xs[0]"),
    "list_insert": plain("KEPT.insert(0, b)"),
    "list_extend": plain("KEPT.extend([b])"),
    "list_add": plain("KEPT.extend(KEPT + [b])"),
    "list_repeat": plain("xs = [b] * 2\n    @ xs[1]"),
    "list_slice": plain("KEPT[0:0] = [b]"),
    "list_pop": plain("xs = [b]\n    x = xs.pop()\n    @ x"),
    "dict_value": plain('d = {"a": b}\n    @ d["a"]'),
    "dict_get": plain('d: dict[str, N] = {}\n    x = d.get("a", b)\n    @ x'),
    "dict_set_default": plain('d: dict[str, N] = {}\n    x = d.setdefault("a", b)\n    @ x'),
    "dict_pop_default": plain('d: dict[str, N] = {}\n    x = d.pop("a", b)\n    @ x'),
    "list_reversed": plain("for x in reversed([b, b]):\n        @ x"),
    "maximum_key": called("def key§(o: N) -> int:\n    @ o\n    return o.n", "x = max([b, b], key=key§)\n    @ x"),
    "minimum_of_two": called("def key§(o: N) -> int:\n    return o.n", "x = min(b, b, key=key§)\n    @ x"),
    "reduced": called("def f§(m: int, o: N) -> int:\n    @ o\n    return m", "reduce(f§, [b], 0)"),
    "deque_append": plain("d: deque[N] = deque()\n    d.append(b)\n    @ d.pop()"),
    "dict_key": "\nclass M§:\n    def __init__(self, n: int) -> None:\n        self.n = n\n\n\ndef use§(k: int) -> int:\n    b = M§(k + 1)\n    d = {b: 1}\n    for x in d:\n        SEEN.append(x.n)\n    return b.n\n",
    "set_literal": "\nclass M§:\n    def __init__(self, n: int) -> None:\n        self.n = n\n\n\ndef use§(k: int) -> int:\n    b = M§(k + 1)\n    s = {b}\n    SEEN.append(len(s))\n    return b.n\n",
    "next_default": plain("it = iter(KEPT)\n    x = next(it, b)\n    @ x"),
    "identity": plain("SEEN.append(1 if b is b else 2)"),
    "expression_alone": plain("b\n    N(k)"),
    "has_attribute": plain('SEEN.append(1 if hasattr(b, "n") else 2)'),
    "get_attribute": plain('SEEN.append(getattr(b, "n"))'),
    "get_attribute_default": plain('x = getattr(HELD, "o", b)\n    if x is not None:\n        @ x'),
    "copied": plain("x = copy.copy(b)\n    x.n += 1\n    @ x"),
    "typed_local": "\ndef use§(k: int) -> N:\n    b = N(k + 1)\n    x: N = b\n    return x\n",
    "set_attribute": plain('setattr(b, "n", 9)'),
    "is_instance_narrowed": "\nclass C§(N):\n    pass\n\n\ndef use§(k: int) -> int:\n    b = C§(k + 1)\n    x: N = b\n    if isinstance(x, C§):\n        y = x\n        @ y\n    return b.n\n",
    "field_narrowed": "\nclass C§(N):\n    pass\n\n\ndef use§(k: int) -> int:\n    b = C§(k + 1)\n    h = Holder()\n    h.o = b\n    if isinstance(h.o, C§):\n        y = h.o\n        @ y\n    return b.n\n",
    "union_some_members": "\ndef f§(o: N | int) -> int:\n    if isinstance(o, N):\n        @ o\n    return 1\n\n\ndef use§(k: int) -> int:\n    b = N(k + 1)\n    x: N | int | None = b if k >= 0 else None\n    if x is not None:\n        f§(x)\n    return b.n\n",
    "identity_chain": plain("c = N(k)\n    SEEN.append(1 if b is c is b else 2)"),
    "type_name": plain("SEEN.append(len(type(b).__name__))"),
    # -- a module of the library
    "thread_argument": called("from threading import Thread\n\n\ndef f§(o: N) -> None:\n    @ o", "t = Thread(target=f§, args=(b,))\n    t.start()\n    t.join()"),
    "thread_method": "\nfrom threading import Thread\n\n\nclass C§(N):\n    def m(self) -> None:\n        @ self\n\n\ndef use§(k: int) -> int:\n    b = C§(k + 1)\n    t = Thread(target=b.m)\n    t.start()\n    t.join()\n    return b.n\n",
    "thread_closure": called("from threading import Thread", "def g() -> None:\n        @ b\n\n    t = Thread(target=g)\n    t.start()\n    t.join()"),
    "thread_lambda": called("from threading import Thread\n\n\ndef f§(o: N) -> None:\n    @ o", "t = Thread(target=lambda: f§(b))\n    t.start()\n    t.join()"),
    "thread_run": "\nfrom threading import Thread\n\n\nclass T§(Thread):\n    def __init__(self, o: N) -> None:\n        super().__init__()\n        self.o = o\n\n    def run(self) -> None:\n        @ self.o\n\n\ndef use§(k: int) -> int:\n    b = N(k + 1)\n    t = T§(b)\n    t.start()\n    t.join()\n    return b.n\n",
    "lock_held": "\nfrom threading import Lock\n\n\nclass C§(N):\n    def __init__(self, n: int) -> None:\n        super().__init__(n)\n        self.lock = Lock()\n\n\ndef use§(k: int) -> int:\n    b = C§(k + 1)\n    with b.lock:\n        @ b\n    return b.n\n",
    "random_choice": called("import random", "x = random.choice([b])\n    @ x"),
    "random_choices": called("import random", "x = random.choices([b], k=2)[1]\n    @ x"),
    "random_sample": called("import random", "x = random.sample([b], 1)[0]\n    @ x"),
    "random_shuffle": called("import random", "xs = [b, b]\n    random.shuffle(xs)\n    @ xs[1]"),
    "datetime_zone": "\nfrom datetime import datetime, timedelta, tzinfo\n\n\nclass Z§(tzinfo):\n    def __init__(self, n: int) -> None:\n        self.n = n\n\n    def utcoffset(self, dt: datetime | None, /) -> timedelta | None:\n        SEEN.append(self.n)\n        return timedelta(minutes=self.n)\n\n    def tzname(self, dt: datetime | None, /) -> str | None:\n        return \"z\"\n\n    def dst(self, dt: datetime | None, /) -> timedelta | None:\n        return None\n\n\nTIMES§: list[datetime] = []\n\n\ndef use§(k: int) -> int:\n    b = Z§(k + 1)\n    d = datetime(2024, 3, 5, 13, tzinfo=b)\n    TIMES§.append(d)\n    SEEN.append(len(d.isoformat()))\n    return b.n\n\n\ndef after§() -> None:\n    for d in TIMES§:\n        SEEN.append(len(d.isoformat()))\n",
    # -- what is spread into a call
    "function_star_two": called("def g§(o: N) -> N:\n    return o\n\n\ndef f§(*os: N) -> int:\n    for o in os:\n        @ o\n    return 1", "xs = [b]\n    f§(*xs, g§(b))"),
    "method_star": method("m(self, *os: N) -> int", "c.m(*[b], b)", "os[1]"),
    # -- the function's own statements and expressions
    "store_field": plain("HELD.o = b"),
    "store_global": plain("global LAST\n    LAST = b"),
    "store_item": plain("xs = [N(0)]\n    xs[0] = b\n    @ xs[0]"),
    "store_dict": plain("d: dict[int, N] = {}\n    d[1] = b\n    @ d[1]"),
    "store_own_field": plain("b.n = 5\n    b.n += 2"),
    "conditional": plain("x = b if k > 0 else N(1)\n    @ x"),
    "conditional_kept": plain("KEPT.append(b if k > 0 else N(1))"),
    "or_condition": "\nclass M§:\n    def __init__(self, n: int) -> None:\n        self.n = n\n\n\ndef use§(k: int) -> int:\n    b = M§(k + 1)\n    m: M§ | None = b if k > 0 else None\n    SEEN.append(1 if m or k > 5 else 2)\n    return b.n\n",
    "and_condition": plain("m: N | None = b if k > 0 else None\n    SEEN.append(1 if m is not None and m.n > 5 else 2)"),
    "optional": plain("x: N | None = b if k >= 0 else None\n    if x is not None:\n        @ x"),
    "union": plain("x: N | int = b if k >= 0 else 1\n    if isinstance(x, N):\n        @ x"),
    "union_wider": "\ndef use§(k: int) -> int:\n    b = N(k + 1)\n    x: N | int = b if k >= 0 else 1\n    y: N | int | str = x\n    if isinstance(y, N):\n        @ y\n    return b.n\n",
    "subclass_narrowed": "\nclass C§(N):\n    def m(self) -> int:\n        @ self\n        return 1\n\n\ndef use§(k: int) -> int:\n    b = C§(k + 1)\n    x: N = b\n    if isinstance(x, C§):\n        return x.m()\n    return 0\n",
    "match_class": plain("x: N | int = b if k >= 0 else 1\n    match x:\n        case N() as y:\n            @ y\n        case _:\n            pass"),
    "walrus": plain("if (x := b).n > 0:\n        @ x"),
    "unpack": plain("x, m = b, 1\n    SEEN.append(m)\n    @ x"),
    "tuple_item": plain("t = (b, 1)\n    @ t[0]"),
    "comprehension": plain("xs = [x for x in [b]]\n    @ xs[0]"),
    "comprehension_captured": plain("xs = [b for _ in range(2)]\n    @ xs[1]"),
    "generator_expression": plain("SEEN.append(sum(y.n for y in [b, b]))"),
    "generator_expression_list": plain("xs = list(y for y in [b])\n    @ xs[0]"),
    "returned": plain("SEEN.append(k)", "N", "return b"),
    "returned_in_list": plain("SEEN.append(k)", "list[N]", "return [b]"),
    "returned_in_tuple": plain("SEEN.append(k)", "tuple[int, N]", "return k, b"),
    "returned_in_try": "\ndef use§(k: int) -> N:\n    b = N(k + 1)\n    try:\n        return b\n    finally:\n        SEEN.append(k)\n",
    "raised": "\nclass E§(Exception):\n    def __init__(self, o: N) -> None:\n        super().__init__(o.n)\n        self.o = o\n\n\ndef f§(k: int) -> int:\n    b = N(k + 1)\n    raise E§(b)\n\n\ndef use§(k: int) -> int:\n    try:\n        return f§(k)\n    except E§ as e:\n        fill(k)\n        @ e.o\n        return e.o.n\n",
    "yielded": "\ndef g§(k: int) -> Iterator[N]:\n    b = N(k + 1)\n    yield b\n\n\ndef use§(k: int) -> int:\n    for x in g§(k):\n        @ x\n    return 1\n",
    "yielded_from": "\ndef h§(o: N) -> Iterator[N]:\n    yield o\n\n\ndef g§(o: N) -> Iterator[N]:\n    yield from h§(o)\n\n\ndef use§(k: int) -> int:\n    b = N(k + 1)\n    for x in g§(b):\n        @ x\n    return 1\n",
    "sent": "\ndef g§() -> Generator[int, N, None]:\n    x = yield 1\n    @ x\n    yield 2\n\n\ndef use§(k: int) -> int:\n    b = N(k + 1)\n    g = g§()\n    next(g)\n    return g.send(b)\n",
    "awaited": "\nasync def g§(o: N) -> N:\n    return o\n\n\nasync def f§(k: int) -> int:\n    b = N(k + 1)\n    x = await g§(b)\n    @ x\n    return 1\n\n\ndef use§(k: int) -> int:\n    c = f§(k)\n    try:\n        c.send(None)\n    except StopIteration:\n        pass\n    return 1\n",
    "loop_last_two": "\ndef use§(k: int) -> int:\n    last: N | None = None\n    t = 0\n    for i in range(4):\n        b = N(k + i)\n        if last is not None:\n            t = t * 10 + last.n\n        last = b\n    return t\n",
    "loop_list": "\ndef use§(k: int) -> int:\n    xs: list[N] = []\n    for i in range(4):\n        b = N(k + i)\n        xs.append(b)\n    return sum([x.n for x in xs])\n",
    "loop_handed": "\ndef f§(o: N) -> int:\n    @ o\n    return 1\n\n\ndef use§(k: int) -> int:\n    t = 0\n    for i in range(4):\n        b = N(k + i)\n        t += f§(b)\n    return t\n",
}
