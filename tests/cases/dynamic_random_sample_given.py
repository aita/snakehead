# snakehead: mode=python
import random


def gen():
    yield 1
    yield 2
    yield 3


def f(name, xs):
    try:
        print(name, len(random.sample(xs, 2)))
    except Exception as e:
        print(name, type(e).__name__, e)


f("gen", gen())
f("list", [1, 2, 3])
f("tuple", (1, 2, 3))
f("set", {1, 2, 3})
f("iter", iter([1, 2]))
f("range", range(5))
f("str", "abc")
f("dict", {1: 2, 3: 4})
f("map", map(str, [1, 2]))
f("int", 5)


def g():
    try:
        print(random.sample(gen(), 2))
    except TypeError as e:
        print("TypeError", e)


g()
