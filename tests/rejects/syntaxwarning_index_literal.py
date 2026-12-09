# error: 4:13: list indices must be integers or slices, not tuple; perhaps you missed a comma? (a SyntaxWarning in CPython)
# cpython: SyntaxWarning
def rows() -> list[list[int]]:
    return [[1, 2] [3, 4]]
