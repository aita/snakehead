# Constructs outside the slice taken as opaque: the rest of the function is still checked.
from snakehead.pragma import noraise


class Box:
    def __init__(self, n: int) -> None:
        self.n = n


def half(x: int) -> float:
    tag = b"half"  # bytes: keeps the function outside the slice
    return (x % 100) / 2 + len(tag) - 4


def keep(b: Box, out: list[Box]) -> bytes:  # bytes: outside the slice
    out.append(b)
    return b""


def peek(b: Box) -> float:
    tag = b"peek"  # bytes: keeps the function outside the slice
    return b.n / 2 + len(tag) - 4


# raise set verified even with the worst case: the opaque part's exception is caught
def caught(x: int) -> int:
    try:
        half(x)
    except BaseException:
        return 0
    return x + 1


# raise set verified only given the compiler's raise set of half (which raises nothing)
@noraise
def trusted(x: int) -> int:
    half(x)
    return x * 2


# a local object passed to a call that keeps it: the compiler puts it on the heap
def kept(out: list[Box]) -> int:
    b = Box(3)
    keep(b, out)
    return b.n


# a local object only lent to the opaque call
def lent() -> int:
    b = Box(4)
    peek(b)
    return b.n


def main() -> None:
    out: list[Box] = []
    print(caught(3), trusted(4), kept(out), lent())


main()
