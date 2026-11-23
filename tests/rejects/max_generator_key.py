# error: 3:16: max() of a generator expression with key= is not supported yet
def f(xs: list[int]) -> int:
    return max((x for x in xs), key=lambda x: -x)
