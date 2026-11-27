# error: 10:5: except Exception around code that can fault
def check(n: int) -> int:
    if n < 0:
        raise ValueError("negative")
    return n

def f(n: int) -> int:
    try:
        return check(n)
    except Exception:
        return 0
