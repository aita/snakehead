# error: 3:11: raise ValueError(...) takes one str message (or none)
def f(n: int) -> None:
    raise ValueError("bad", n)
