# error: 3:8: a union (int | str) as a condition is not supported yet: test isinstance() or `is None` first
def f(v: int | str) -> bool:
    if v:
        return True
    return False
