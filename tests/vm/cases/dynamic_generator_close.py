# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""What generator.close() gives."""
def g(how):
    try:
        yield 1
    except GeneratorExit:
        if how == 0:
            return 5
        if how == 1:
            raise
        if how == 2:
            return
        if how == 3:
            raise KeyError("k")
        if how == 4:
            yield 2
    return "end"


for how in range(6):
    x = g(how)
    next(x)
    try:
        print(how, x.close(), x.close())
    except (KeyError, RuntimeError) as e:
        print(how, type(e).__name__, e)
x = g(0)
print(x.close(), list(x))
x = g(0)
print(list(x), x.close())


def outer():
    r = yield from g(0)
    print("inner gave", r)
    return "outer"


x = outer()
next(x)
print(x.close())


def typed(n: int):
    try:
        yield n
    except GeneratorExit:
        return n + 1


y = typed(3)
next(y)
print(y.close())
for f in [typed]:
    z = f(8)
    next(z)
    print(z.close())
