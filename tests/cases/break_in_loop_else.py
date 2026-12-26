# SPDX-License-Identifier: MIT
# A break in the else block of an inner loop leaves the outer one: what is known after the outer loop
# (narrowing, the code after `while True`, the names bound) has it for one of its ends


def after_test(x: int | str) -> str:
    while isinstance(x, str):
        for _ in range(1):
            pass
        else:
            break
        x = x[1:]
    return str(x) + "!"


def after_assignment(x: int | str) -> str:
    while isinstance(x, str):
        while False:
            pass
        else:
            if len(x) > 1:
                break
        x = 1
    return "str" if isinstance(x, str) else str(x + 1)


def after_none(x: int | None) -> str:
    while x is None:
        for _ in range(0):
            pass
        else:
            break
        x = 3
    return "none" if x is None else str(x + 1)


def two_deep(x: int | None) -> str:
    while x is None:
        for _ in range(1):
            pass
        else:
            for _ in range(1):
                pass
            else:
                break
        x = 3
    return "none" if x is None else str(x + 1)


def inner_only(x: int | None) -> int:
    while x is None:
        for i in range(3):
            if i == 1:
                break
        x = 3
    return x + 1  # (no break of its own: an int)


def reached(n: int) -> int:
    while True:
        for i in range(n):
            if i == 2:
                break
        else:
            break
        n -= 1
    print("left", n)
    return n


def bound(n: int) -> str:
    while True:
        while n > 5:
            n -= 1
        else:
            s = "bound"
            break
    return s


def with_else(n: int) -> str:
    out = ""
    while n > 0:
        for i in range(n):
            if i == 3:
                break
        else:
            out += "b"
            break
        n -= 5
    else:
        out += "e"
    return out


print(after_test("abc"), after_test(4), after_assignment("abc"), after_assignment("a"))
print(after_none(None), after_none(4), two_deep(None), two_deep(4), inner_only(None))
print(reached(5), bound(9), with_else(5), with_else(6), with_else(3), with_else(0))
