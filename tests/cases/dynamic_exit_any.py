# snakehead: mode=python
"""An __exit__ of dynamic code that takes *args, or hints some parameters, called by a with on a known class or\nby one on an object known when it runs."""


class V:
    def __enter__(self):
        return self

    def __exit__(self, *a):
        print(len(a), a[0], repr(a[1]))
        return len(a) == 3 and a[1] is not None


class M:
    def __enter__(self):
        return self

    def __exit__(self, t, v: BaseException | None, tb):
        print(t, repr(v))
        return "yes"


class T:
    def __enter__(self):
        return self

    def __exit__(self, t, v: BaseException | None, tb: object) -> None:
        print("T", repr(v))


def go(m):
    with m as x:
        print(x is m)
        raise ValueError(1)


def quiet(m):
    with m:
        return 5


go(V())
with V() as v:
    raise KeyError("k")
print(quiet(V()), quiet(M()), quiet(T()))
go(M())
with M():
    raise OSError("o")

o = [M(), T(), V()]
for m in o:
    print(m.__exit__(None, None, None))
try:
    go(T())
except ValueError as e:
    print("out", repr(e))
