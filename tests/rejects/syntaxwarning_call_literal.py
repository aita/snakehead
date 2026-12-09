# error: 4:13: 'tuple' object is not callable; perhaps you missed a comma? (a SyntaxWarning in CPython)
# cpython: SyntaxWarning
def pairs() -> list[tuple[int, int]]:
    return [(1, 2) (3, 4)]
