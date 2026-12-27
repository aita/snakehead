# error: 6:9: del rows: only a name without a hint can be unbound
# snakehead: dynamic
def f(n):
    rows: list[int] = [n]
    print(rows)
    del rows


f(1)
