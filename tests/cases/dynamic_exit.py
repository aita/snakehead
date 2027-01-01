# snakehead: mode=python
"""The __exit__ of dynamic code: it takes any object and swallows the exception by the truth of what it
returns, asked while the exception is handled."""
class T:
    def __bool__(self):
        print("asked")
        raise KeyError("b")


class W:
    def __init__(self, r):
        self.r = r

    def __enter__(self):
        return self

    def __exit__(self, t, v, tb):
        print("exit", t, repr(v), tb is None)
        return self.r


class V(W):
    def __exit__(self, t, v, tb):
        print("V")
        return super().__exit__(t, v, tb)




def go(m: W):
    try:
        with m:
            raise ValueError("v")
        print("swallowed")
    except (KeyError, ValueError) as e:
        print(repr(e), repr(e.__context__))


def noexc(m: W):
    for i in range(3):
        with m as x:
            if i == 0:
                continue
            if i == 1:
                break
    with m:
        return x.r


def fin(m: W):
    with m:
        try:
            return 1
        finally:
            raise ValueError("f")
    return 2


def gen(m: W):
    with m:
        yield 1
        raise ValueError("g")
    yield 2


for r in [T(), 1, 0, None, "", "a", [], {1: 2}]:
    go(W(r))
    go(V(r))
print(noexc(W(3)))
print(noexc(V(T())) is None)
print(fin(W(1)))
print(list(gen(W("x"))))
try:
    print(list(gen(W(T()))))
except KeyError as e:
    print(repr(e), repr(e.__context__))
w = W(5)
print(w.__exit__(None, None, None))


def callit(o):
    return o.__exit__(1, "two", [3])


print(callit(W(7)), callit(V("s")))


class Mixed:
    def __enter__(self):
        return 3

    def __exit__(self, t, v: BaseException | None, tb):
        print(t is None, v is None, tb is None)
        t = 5
        return t


class Bools:
    def __enter__(self):
        return self

    def __exit__(self, t, v, tb) -> bool:
        if v is not None:
            return isinstance(v, KeyError)
        return False


class Nones:
    def __enter__(self):
        return self

    def __exit__(self, t, v, tb):
        print("none", v)


with Mixed() as three:
    print(three)
    raise OSError(2, "no")
with Bools():
    raise KeyError(1)
try:
    with Bools(), Nones():
        raise IndexError("i")
except IndexError as e:
    print(e)


class Keep:
    def __init__(self):
        self.seen = []

    def __enter__(self):
        return self

    def __exit__(self, t, v, tb):
        self.seen.append((t.__name__ if t else None, v))
        if v is None:
            raise RuntimeError("from exit")
        return [0] * 3


def keep(k: Keep):
    for i in range(400):
        with k:
            raise ValueError("n" * i)
    print(len(k.seen), k.seen[3])
    try:
        with k:
            pass
    except RuntimeError as e:
        print(e)


keep(Keep())
