# error: 6:9: return inside finally is not allowed
def f(a: int) -> int:
    try:
        a += 1
    finally:
        return a
# cpython: SyntaxWarning (PEP 765)
