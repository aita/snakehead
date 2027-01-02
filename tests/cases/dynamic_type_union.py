# snakehead: mode=python
"""int | None and list[int] as values: their text, ==, hash(), isinstance() and issubclass()."""

from typing import TypeVar

T = TypeVar("T")


class P:
    pass


def either(a, b):
    return a | b


def of(t, *args):
    return t[args if len(args) != 1 else args[0]]


def says(f, *args):
    try:
        print(f(*args))
    except TypeError as e:
        print("TypeError:", e)


x = int | None
print(x, x == (None | int), isinstance(3, x), isinstance("a", x), type(x), type(x).__name__)
print(either(int, str), either(P, int), either(int, int), either(either(int, str), P), either(None, str), [either(str, float)])
print(either(int, str) == either(str, int), either(int, str) == either(int, P), either(int, str) != int, int == either(int, str))
print(hash(either(int, str)) == hash(either(str, int)), {either(int, str): "found"}[either(str, int)])
print(isinstance(P(), either(P, int)), isinstance(P(), either(str, int)), isinstance(True, either(int, str)), issubclass(bool, either(str, int)))
print(isinstance(2.5, (str, either(int, float))), issubclass(P, either(int, str)), callable(P))
print(either(either(int, str), either(str, float)), either(int, T), either(of(list, T), int), of(dict, str, either(int, None)))
print(of(list, int), of(tuple, int, str), of(tuple), type(of(list, int)), of(list, int) == of(list, int), of(set, P))
says(isinstance, None, x)
says(either, int, 3)
says(either, "a", int)
says(either, None, None)
says(isinstance, [1], of(list, int))
says(isinstance, 1, either(int, of(list, int)))
says(isinstance, [1], either(int, of(list, int)))
says(of, int, str)
