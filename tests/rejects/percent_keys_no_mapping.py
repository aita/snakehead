# error: 3:22: format requires a mapping
def f(n: int) -> str:
    return "%(a)s" % n
