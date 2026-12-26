"""[None] * n where the hint is a list of T | None."""
class D:
    def __init__(self, n: int) -> None: self.n = n
def f(k: int) -> int:
    xs: list[D | None] = [None] * k
    ys: list[int | None] = [None for _ in range(k)]
    zs: list[str | None] = [None, None]
    ws: list[int | None] = 3 * [None]
    xs[0] = D(3); ys[1] = 5; zs[0] = "a"; ws[2] = 1
    x = xs[0]
    return (x.n if x is not None else 0) + len(ys) + len(zs) + len(ws)
print(f(3))
