"""Nested functions that call each other through the enclosing function's names, without a
cycle: no recursion warning (a forward reference's test is no call of a function value). A
nested function that calls itself is on a cycle and warned."""


def outer(n: int) -> int:
    def a() -> int:
        return b() + 1

    def b() -> int:
        return c() + 1

    def c() -> int:
        return n

    return a()


def counted(n: int) -> int:
    def down(k: int) -> int:
        return 0 if k == 0 else 1 + down(k - 1)

    return down(n)


print(outer(3), counted(4))
