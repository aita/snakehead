# error: 4:12: "\u" is an invalid escape sequence (a SyntaxWarning in CPython): did you mean "\\u"?
# cpython: SyntaxWarning
def raw() -> bytes:
    return b"\u0041"
