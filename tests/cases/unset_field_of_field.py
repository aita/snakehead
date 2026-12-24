# SPDX-License-Identifier: MIT
# A field that may be read before it is set, of an object read from another object's field: read,
# written, asked for with hasattr(), and with a default of its class
import io


class A:
    def __init__(self, k: int) -> None:
        self.k = k
        self.reset()

    def reset(self) -> None:
        pass


class Late(A):
    d: int = 7

    def __init__(self, k: int) -> None:
        super().__init__(k)
        self.x = k
        self.y = "s"
        if k > 2:
            self.d = k

    def reset(self) -> None:
        print(hasattr(self, "x"), hasattr(self, "d"))


class Holder:
    def __init__(self, a: Late, b: Late | None) -> None:
        self.a = a
        self.b = b

    def get(self) -> tuple[int, int, bool, bool]:
        return (self.a.x, self.a.d, hasattr(self.a, "x"), hasattr(self.a, "d"))

    def change(self) -> str:
        self.a.x = 9
        self.a.x += 1
        self.a.d = self.a.d + 2
        self.a.y = self.a.y + "u"
        if self.b is not None:
            self.b.y = "t"
            self.b.d = self.b.d + 1
            return self.a.y + self.b.y + str(self.b.d)
        return self.a.y


# (its __init__ calls its base's on two paths: BufferedIOBase's own fields may be unset in it)
class Reader(io.BufferedIOBase):
    def __init__(self, k: int) -> None:
        if k > 1:
            super().__init__()
        else:
            super().__init__()
        self.k = k

    def readable(self) -> bool:
        return self.k > 1


class Outer:
    def __init__(self, r: Reader) -> None:
        self.r = r

    def state(self) -> tuple[bool, bool, int]:
        before = self.r.closed
        self.r.close()
        return (before, self.r.closed, self.r.k)


h = Holder(Late(4), Late(1))
print(h.get(), h.change(), h.get(), h.a.x, h.a.y)
print(Holder(Late(1), None).change())
print(Outer(Reader(3)).state(), Outer(Reader(0)).state(), Reader(2).readable())
