# error: 6:9: 'return' in a 'finally' block (a SyntaxWarning in CPython)
def f(a: int) -> int:
    try:
        a += 1
    finally:
        return a
# cpython: SyntaxWarning (PEP 765)
