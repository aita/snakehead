# error: 4:12: 'set' object is not subscriptable; perhaps you missed a comma? (a SyntaxWarning in CPython)
# cpython: SyntaxWarning
def first() -> int:
    return {1, 2}[0]
