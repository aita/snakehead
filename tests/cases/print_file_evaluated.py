"""print(..., file=EXPR) evaluates its values and keywords, then makes the texts."""

import io


class X:
    def __init__(self, n: int) -> None:
        self.n = n

    def __str__(self) -> str:
        print("str", self.n)
        return f"X{self.n}"


def ev(n: int) -> int:
    print("ev", n)
    return n


o = io.StringIO()


def out(n: int) -> io.StringIO:
    print("file", n)
    return o


x = X(1)
print(x, ev(2), file=out(3))
print(ev(2), x, sep=str(ev(5)), file=out(3), end=str(ev(6)))
print(x, "a", None, file=o)
print(x, ev(7), x, file=o)
print(file=out(4))
print(repr(o.getvalue()))

print("done")
