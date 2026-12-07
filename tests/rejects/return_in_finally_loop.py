# error: 7:13: return inside finally is not allowed
def f(xs: list[int]) -> int:
    try:
        print(len(xs))
    finally:
        for x in xs:
            return x
    return 0
