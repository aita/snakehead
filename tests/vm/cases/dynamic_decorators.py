# snakehead: mode=python
# Decorators of dynamic code: functions of any type, as values
import functools


def twice(f):
    print("deco")

    @functools.wraps(f)
    def w(x):
        return f(f(x))

    return w


@twice
def g(x):
    return x + 1


print(g(1), g(1.5))


def hundred(f):
    def w(x):
        return f(x) + 100

    return w


@hundred
def rec(n):
    return 0 if n == 0 else rec(n - 1) + 1


print(rec(3))
