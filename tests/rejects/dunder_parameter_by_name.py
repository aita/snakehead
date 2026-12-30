# error: 6:9: __x is a positional-only parameter
def f(__x: int) -> int:
    return __x


print(f(__x=3))
