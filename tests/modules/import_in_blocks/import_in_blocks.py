"""Imports inside the compound statements of functions: each runs where it stands."""


def guarded(n: int) -> int:
    print("before", n)
    try:
        import first

        print("in the try")
        got = first.double(n)
        from second import NAME, triple

        print(NAME)
        return got + triple(n)
    finally:
        print("after")


def by_test(n: int) -> int:
    if n > 1:
        import third as t

        return t.VALUE + n
    return n


print(by_test(1))
print(guarded(2))
print(guarded(3))
for i in range(3):
    print(by_test(i))
