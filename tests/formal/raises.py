# The compiler's raise sets, checked by the verified analysis (formal/theories/Raises.v): what
# each function may raise through its handlers, calls and finally blocks, and its locals assigned
# on every path. tests/formal_test.py also runs it under the verified interpreter and CPython.


def div(a: int, b: int) -> int:
    return a // b                       # ZeroDivisionError


def halve(a: int) -> int:
    return a // 2                       # a literal divisor: nothing


def caught(a: int, b: int) -> int:
    try:
        return div(a, b)
    except ArithmeticError:             # a base class catches it
        return 0


def wrong_handler(a: int, b: int) -> int:
    try:
        return div(a, b)
    except ValueError:                  # lets the ZeroDivisionError through
        return 0


def raises_value(n: int) -> int:
    if n < 0:
        raise ValueError
    return n


def assigned(c: bool) -> int:
    if c:
        x = 1
    else:
        x = 2
    return x


def in_loop(n: int) -> int:
    total = 0
    for i in range(0, n, 1):
        k = i * 2
        total += k
    return total


def after_try(a: int) -> int:
    try:
        r = div(a, 3)
    except ZeroDivisionError:
        return -1
    finally:
        a = 0
    return r + a


def main() -> None:
    print(halve(9), caught(7, 0), wrong_handler(7, 2), raises_value(4))
    print(assigned(True), assigned(False), in_loop(5), after_try(10))
    print(wrong_handler(1, 0))


main()
