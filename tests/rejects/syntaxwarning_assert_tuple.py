# error: 4:5: assertion is always true, perhaps remove parentheses? (a SyntaxWarning in CPython)
# cpython: SyntaxWarning
def check(x: int) -> None:
    assert (x > 0, "x must be positive")
