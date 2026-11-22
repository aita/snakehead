# error: 3:5: del is supported only as del d[k] or del xs[i] yet
def f(xs: list[str]) -> None:
    del xs
