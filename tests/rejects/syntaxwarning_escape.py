# error: 4:12: "\d" is an invalid escape sequence (a SyntaxWarning in CPython): did you mean "\\d"?
# cpython: SyntaxWarning
def digits() -> str:
    return "\d+"
