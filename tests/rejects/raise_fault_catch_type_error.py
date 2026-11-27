# error: 5:12: except TypeError: this is a fault, which cannot be caught
def f(n: int) -> int:
    try:
        raise TypeError("no")
    except TypeError:
        return 0
