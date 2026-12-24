# Fields read before they are set (theories/Unset.v): each class's construction, its __init__ with
# its base's inside it, checked against the fields whose reads the compiler tests.
from collections.abc import Callable


class Base:
    def __init__(self, n: int) -> None:
        self.n = n
        self.show()

    def show(self) -> None:
        print("Base", self.n)


# its show() runs before `late` is set
class Late(Base):
    def __init__(self) -> None:
        self.early = 1
        super().__init__(2)
        self.late = 3

    def show(self) -> None:
        print("Late", self.early, hasattr(self, "late"))


# after a return
class Early:
    def __init__(self, n: int) -> None:
        self.n = n
        if n > 1:
            return
        self.rest = 2


# a function over `self`, which nothing can call before the last field
class Held:
    def __init__(self, n: int) -> None:
        self.n = n
        self.get: Callable[[], int] = lambda: self.n + 1
        self.last = self.n


class Refused(Exception):
    def __init__(self, code: int) -> None:
        super().__init__(f"refused {code}")
        self.code = code


def main() -> None:
    Late().show()
    e = Early(2)
    print(e.n, hasattr(e, "rest"), Early(1).rest)
    print(Held(4).get(), Held(5).last)
    try:
        raise Refused(7)
    except Refused as r:
        print(r, r.code)


if __name__ == "__main__":
    main()
