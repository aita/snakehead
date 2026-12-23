"""A finally, an __exit__ or a cleanup that a return, a break or a continue runs, and which raises: what it
raises is not for the except clauses and cleanups of the statements the jump has left."""
from collections.abc import Iterator
class G:
    def __init__(self, n: str, bad: bool) -> None:
        self.n = n
        self.bad = bad
    def __enter__(self) -> "G":
        return self
    def __exit__(self, t: object, e: BaseException | None, tb: object) -> None:
        print("exit", self.n, e)
        if self.bad:
            raise ValueError("from exit " + self.n)
def boom(s: str) -> None:
    raise KeyError(s)
def a() -> int:
    try:
        return 1
    except KeyError as e:
        print("wrong", e)
    finally:
        print("fin")
        boom("a")
    return 2
def b() -> int:
    for i in range(3):
        try:
            try:
                if i == 1:
                    break
                continue
            except ArithmeticError as e:
                print("wrong", e)
        finally:
            print("fin", i)
            if i == 1:
                print(1 // 0)
    return 3
def c() -> int:
    try:
        try:
            return 5
        except KeyError as e:
            print("wrong", e)
    finally:
        boom("c")
    return 6
def d() -> int:
    with G("outer", False):
        try:
            with G("inner", True):
                return 1
        except ValueError as e:
            print("right", e)
    return 7
def e() -> int:
    try:
        with G("o", True):
            with G("i", False):
                return 1
    except ValueError as e:
        print("right", e, e.__context__)
        return 8
    finally:
        print("fin e")
def g() -> Iterator[int]:
    try:
        yield 1
        yield 2
    finally:
        print("closed")
def h() -> int:
    try:
        for x in g():
            try:
                return x
            except KeyError as e:
                print("wrong", e)
            finally:
                boom("h")
    except KeyError as e:
        print("right", e)
    return 9
def k() -> int:
    try:
        boom("k")
    except KeyError as e:
        try:
            return 1
        finally:
            print(repr(e), 1 // 0)
    return 2
def m() -> Iterator[int]:
    for i in range(4):
        try:
            yield i
            if i == 1:
                continue
            if i == 2:
                return
        except ZeroDivisionError as e:
            print("wrong", e)
        finally:
            print("fin m", i)
            if i == 2:
                print(1 // 0)
def n() -> int:
    return sum(m())
for f in [a, b, c, d, e, h, k, n]:
    try:
        print("r", f())
    except Exception as x:
        print(type(x).__name__, x, repr(x.__context__))
