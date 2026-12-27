# error: 2:11: unknown type range
def f(xs: range) -> int:
    return len(xs)


print(f(range(3)))
