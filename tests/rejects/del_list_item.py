# error: 3:5: del is supported only as del d[k] for a dict yet
def f(xs: list[int]) -> None:
    del xs[0]
