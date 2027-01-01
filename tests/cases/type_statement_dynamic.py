# snakehead: mode=python
type Num = int
type Names = list[str]


def f(x: Num, ys: Names) -> Num:
    return x + len(ys)


def g(x):
    return f(x, ["a", "b"])


print(g(1), f(2, []))
