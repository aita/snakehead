# error: 3:5: del is supported only as del d[k] or del xs[i] yet (in dynamic code of a local too)
def f(xs: list[str]) -> None:
    del xs
