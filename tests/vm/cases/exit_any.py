# snakehead: dynamic
"""An __exit__ of dynamic code swallows the exception by the truth of what it returns (the C++ path
refuses such a class: its __exit__ takes and returns Anys)."""
class CM:
    def __init__(self, r):
        self.r = r

    def __enter__(self):
        return self

    def __exit__(self, t, v, tb):
        print("exit", t is None, v)
        return self.r


class Typed:
    def __enter__(self):
        return 1

    def __exit__(self, t, v, tb):
        print("exit2", t is None)


def go(r):
    try:
        with CM(r):
            raise ValueError("x")
        print("swallowed")
    except ValueError as e:
        print("raised", e)


for r in [True, 1, "a", [0], False, 0, "", None, []]:
    go(r)
with CM(1) as c:
    print(c.r)
with Typed() as x:
    print(x)
