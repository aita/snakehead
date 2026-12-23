# snakehead: dynamic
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
