# error: 4:12: "\777" is an invalid octal escape sequence (a SyntaxWarning in CPython): did you mean "\\777"?
# cpython: SyntaxWarning
def octal() -> str:
    return "\777"
