# error: 6:5: writing it from a closure too is not supported
def outer() -> int:
    def g() -> int:
        return x

    def h() -> None:
        nonlocal x
        x += 1

    x = 5
    return g()


print(outer())
