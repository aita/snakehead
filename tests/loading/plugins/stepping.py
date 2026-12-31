"""Iterators given to typed code (../steps.py), which has to be given what its hint says: the values of another iterable are converted, or refused, one by one."""
import steps_api as api


def own(n):
    for i in range(n):
        yield i


def attempt(name, f):
    try:
        print(name, f())
    except TypeError as e:
        print(name, "TypeError", e)


def main():
    attempt("none", lambda: api.maybe(None))
    attempt("numbers", lambda: api.total(api.numbers(4)))
    attempt("numbers, maybe", lambda: api.maybe(api.numbers(4)))
    attempt("of a class below", lambda: api.corners(api.squares()))
    attempt("own, as objects", lambda: api.texts(str(x) for x in own(3)))
    attempt("own", lambda: api.total(own(3)))
    attempt("own, maybe", lambda: api.maybe(own(3)))
    attempt("floats", lambda: api.total(api.halves()))
    attempt("words", lambda: api.total(api.words()))
    attempt("words, as objects", lambda: api.texts(api.words()))
    attempt("a list", lambda: api.total([1, 2]))
    attempt("map", lambda: api.mapped([1, 2], lambda x: f"<{x}>"))
    attempt("filter", lambda: api.kept([1, 2], lambda x: x == 1))
