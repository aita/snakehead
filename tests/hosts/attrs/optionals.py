"""`X | None` of a value type across the boundary (tests/vm_test.py): a host's std::optional,
as an argument and a result, None and a value."""
from shapes import greet, half, scaled


def main() -> None:
    k: int | None = 21
    print(scaled(), scaled(None), scaled(4), scaled(k, 3), scaled(n=5))
    s = scaled(7)
    if s is not None:
        print(s + 1)
    big: int | None = 2**50
    print(scaled(big), scaled(-3))
    try:
        print(scaled(2**70))
    except OverflowError as e:
        print("OverflowError:", e)
    print(half(None), half(3.0))
    h = half(-0.5)
    if h is not None:
        print(h)
    who: str | None = "ada"
    print(greet(None), greet(who), greet("bob", True), greet("eve", False), greet("x", None))


main()
