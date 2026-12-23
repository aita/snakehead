"""A variable a nested function assigns (nonlocal), given a value where it was None: narrowed after the
if, and read again with a check once the function may have run."""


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


def two(x: int | None) -> int:
    def f() -> int:
        nonlocal x
        x = None
        return 1

    if x is None:
        return 0
    return x + f()


print(two(3))


def f() -> int:
    x: int | None = None

    def clear() -> None:
        nonlocal x
        x = None

    if x is None:
        x = 3
    clear()
    x += 1
    return x


def g() -> int:
    x: int | None = None

    def clear() -> None:
        nonlocal x
        x = None

    if x is None:
        x = 3
    x += 1
    clear()
    return x + 1


for h in [f, g]:
    try:
        print(h())
    except TypeError as e:
        print("TypeError")
