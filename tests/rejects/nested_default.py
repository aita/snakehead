# error: 4:28: a default value of a nested function must be a constant yet
def f(xs: list[int]) -> int:
    n = len(xs)
    def g(k: int, m: int = n) -> int:
        return k + m
    return g(1)
