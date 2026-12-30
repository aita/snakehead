# error: 6:12: x may be used before it is assigned
def f(a: bool) -> int:
    x: int
    if a:
        x = 1
    return x


print(f(True))
