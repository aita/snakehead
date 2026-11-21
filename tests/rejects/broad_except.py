# error: 8:5: except Exception around code that can fault
class E(Exception):
    pass

def f(xs: list[int]) -> int:
    try:
        return xs[0]
    except Exception:
        return 0
