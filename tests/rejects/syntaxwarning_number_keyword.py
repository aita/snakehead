# error: 4:12: invalid decimal literal (a SyntaxWarning in CPython before a keyword)
# cpython: SyntaxWarning
def pick(x: int) -> int:
    return 1if x else 2
