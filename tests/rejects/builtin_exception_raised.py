# error: 6:11: creating the built-in exception LookupError is not supported: define an exception class of your own
class E(Exception):
    pass

def f(n: int) -> int:
    raise LookupError("bad")
