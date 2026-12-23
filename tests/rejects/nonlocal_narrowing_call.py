# error: 12:9: unsupported operand types int | None and int: x is not narrowed here, as a nested function assigns it (nonlocal x)
# A nested function that assigns x through nonlocal ends x's narrowing where a call in the
# statement may run it: conservative where CPython reads x before the call (outer(None) is 11),
# and the message says why.
def outer(x: int | None) -> int:
    def f() -> int:
        nonlocal x
        x = None
        return 1
    if x is None:
        x = 10
    y = x + f()
    return y


print(outer(None), outer(3))
