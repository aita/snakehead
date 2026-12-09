# error: 4:12: "is" with 'int' literal. Did you mean "=="? (a SyntaxWarning in CPython)
# cpython: SyntaxWarning
def one(x: int) -> bool:
    return x is 1
