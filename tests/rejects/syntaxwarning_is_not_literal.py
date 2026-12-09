# error: 4:12: "is not" with 'str' literal. Did you mean "!="? (a SyntaxWarning in CPython)
# cpython: SyntaxWarning
def other(s: str) -> bool:
    return s is not "a"
