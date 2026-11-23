# error: 3:9: a generator expression is supported only as the argument of sum
def f(xs: list[int]) -> None:
    g = (x * 2 for x in xs)
    print(sum(g))
