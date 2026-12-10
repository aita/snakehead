# error: 4:20: its type is not known here
def outer() -> int:
    def g() -> int:
        return len(xs)

    xs = [1, 2, 3]
    return g()


print(outer())
