# error: 6:12: except ValueError: this is a fault, which cannot be caught
def f(n: int) -> int:
    try:
        if n < 0:
            raise ValueError("negative")
    except ValueError:
        return 0
    return n
