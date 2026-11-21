# error: 3:16: an int where a float is expected
def f(a: int) -> float:
    x: float = a
    return x
