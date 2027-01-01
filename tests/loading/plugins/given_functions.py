# SPDX-License-Identifier: MIT
"""Functions of its own, and built-ins, where typed code takes a Callable (../given_calls.py)."""
import given_calls as api


def attempt(name, f):
    try:
        print(name, f())
    except Exception as e:
        print(name, type(e).__name__, e)


class Key:
    def __init__(self, sign):
        self.sign = sign

    def of(self, x):
        return x * self.sign


def main():
    attempt("sorted", lambda: api.by_key(["ccc", "a", "bb"], len))
    attempt("sorted own", lambda: api.by_key(["ccc", "a", "bb"], lambda s: -len(s)))
    attempt("sort", lambda: api.in_place([1, 3, 2], lambda x: x / 2))
    attempt("sort method", lambda: api.in_place([1, 3, 2], Key(-1).of))
    attempt("min", lambda: api.least([api.P(3), api.P(2)], lambda p: p.n))
    attempt("map", lambda: api.mapped([1, 2], lambda x: f"<{x}>"))
    attempt("filter", lambda: api.kept([1, 2, 3], lambda x: x % 2 == 1))
    attempt("reduce", lambda: api.folded([1, 2, 3], lambda a, b: a * 10 + b))
    seen = []
    attempt("each", lambda: api.each([1, 2], seen.append))
    print(seen)
    attempt("lazily", lambda: list(api.lazily([1, 2], lambda x: x + 5)))
    attempt("given", lambda: api.given(lambda g: g(4) + g(5)))
    attempt("made", lambda: api.made(3)(7))
    attempt("typed there", lambda: api.in_place([1, 3], api.made(-1)))
    attempt("pairs", lambda: api.by_pair([("a", 2), ("b", 1)], lambda p: p[1]))
    attempt("text", lambda: api.text_key([10, 9], lambda x: str(x)))
    attempt("str", lambda: api.mapped([1, 2], str))
    attempt("raises", lambda: api.by_key(["a", "b"], lambda s: [][1]))
    f = Key(2).of
    print(api.back(main) is main, api.back(f) == f, api.back(f)(4), api.made(2) is not api.made(2))
    h = api.Hooks()
    print(h.run(3), h.maybe, h.on(4))
    h.on = main
    h.maybe = f
    print(h.on is main, h.maybe == f, h.maybe(3))
    h.on = abs
    print(h.run(-3), h.on(-4))
    h.maybe = None
    print(h.run(-3))
    print(api.many(*range(20)), api.many(*range(15)), api.many(*range(10), p10=1, p11=2, p12=3, p13=4, p14=5, p19=6))
    s = api.Settings(f17=5, tags=["a"])
    print(s, api.Settings(*range(100, 118)))
    print(api.Table().put(*"abcdefghijklmnopq"), api.Table().put("a", "b", "c", "d", "e", "f", "g", "h", "i", "j", "k", "l", "m", "n", "o", "p", c16="z"))
    print(api.many(1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20))
    for f in (lambda: api.many(*range(21)), lambda: api.many(*range(14)), lambda: api.many(*range(15), p0=1)):
        attempt("many", f)
