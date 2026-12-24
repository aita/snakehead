# SPDX-License-Identifier: MIT
# A __eq__ that declines keeps its answer over a finally clause that compares, and one that raises or
# drops the answer of super().__eq__ leaves nothing of it to the comparison outside.


class Tag:
    def __init__(self, s: str) -> None:
        self.s = s

    def __eq__(self, other: object) -> bool:
        if not isinstance(other, Tag) or self.s == "":
            return NotImplemented
        return self.s == other.s


class Named(Tag):
    pass


class K:
    def __init__(self, n: int | None) -> None:
        self.n = n
        self.tag = Tag("a")

    def __eq__(self, other: object) -> bool:
        if not isinstance(other, K) or self.n is None:
            return NotImplemented
        return self.n == other.n


class L(K):
    def __eq__(self, other: object) -> bool:
        super().__eq__(other)
        return True


class Tried(K):
    def __eq__(self, other: object) -> bool:
        try:
            return super().__eq__(other)
        finally:
            if self.tag == Tag("a"):
                print("same tag")


class Told(K):
    def __eq__(self, other: object) -> bool:
        try:
            return NotImplemented
        finally:
            print(self.tag == self.tag, Tag("") == Tag(""))


class Raising(K):
    def __eq__(self, other: object) -> bool:
        try:
            return NotImplemented
        finally:
            raise ValueError("late")


class Caught(K):
    def __init__(self, n: int | None) -> None:
        super().__init__(n)
        self.inner = Raising(1)

    def __eq__(self, other: object) -> bool:
        try:
            print(self.inner == self.inner)
        except ValueError as e:
            print(e)
        return True


class Branch(K):
    def __eq__(self, other: object) -> bool:
        if isinstance(other, Branch) and other.n == 7:
            super().__eq__(other)
        return isinstance(other, Branch) or super().__eq__(other)


class Late(K):
    def __eq__(self, other: object) -> bool:
        try:
            return NotImplemented
        finally:
            super().__eq__(other)
            self.checked()

    def checked(self) -> None:
        super().__eq__(self)
        try:
            print(Raising(1) == Raising(1))
        except ValueError as e:
            print("caught", e)


def main() -> None:
    a: list[K] = [L(None), L(None)]
    print(a[0] == a[1], a[0] != a[1], a[0] in [a[1]])
    t: list[K] = [Tried(None), Tried(None), Tried(1)]
    print(t[0] == t[0], t[0] == t[1], t[2] == t[2], t[0] != t[0])
    u: list[K] = [Told(None), Told(None)]
    print(u[0] == u[0], u[0] == u[1], u[0] in u)
    c: list[K] = [Caught(1), Caught(2)]
    print(c[0] == c[1], c[0] != c[1])
    f: list[K] = [Late(None), Late(1)]
    print(f[0] == f[0], f[0] == f[1], f[1] != f[1], f[1] in f)
    b: list[K] = [Branch(None), Branch(7), K(None)]
    print(b[0] == b[1], b[1] == b[0], b[0] == b[2], b[0] != b[1])


main()
