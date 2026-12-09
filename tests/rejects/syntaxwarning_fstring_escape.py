# error: 4:12: "\{" is an invalid escape sequence (a SyntaxWarning in CPython): did you mean "\\{"?
# cpython: SyntaxWarning
def braces(n: int) -> str:
    return f"\{n}"
