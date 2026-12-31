"""A field no __init__ came to set: what can still see the object."""
import gc
class A:
    def __init__(self, n: int) -> None:
        if n < 0:
            raise ValueError("n")
        self.xs = [n] * 3
        self.d = {n: "a"}
def f(n: int) -> list[int]:
    if n > 1:
        raise KeyError(n)
    return [n]
class B:
    def __init__(self, n: int) -> None:
        self.xs: list[int] = f(n)
        self.s: set[int] = {n}
class C(B):
    def __init__(self, n: int) -> None:
        try:
            super().__init__(n)
        except KeyError:
            print("caught")
        self.ys = [n]
    def show(self) -> None:
        try:
            print(self.ys, self.xs)
        except AttributeError as e:
            print(e)
def make(n: int) -> None:
    try:
        A(n)
    except ValueError as e:
        print("ValueError", e)
def main() -> None:
    make(1)
    make(-1)
    gc.collect()
    C(2).show()
    C(1).show()
main()
