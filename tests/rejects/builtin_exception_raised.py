# error: 6:11: creating the built-in exception ValueError is not supported: define an exception class of your own
class E(Exception):
    pass

def f(n: int) -> int:
    raise ValueError("bad")
