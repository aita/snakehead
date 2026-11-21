# error: 3:5: str is immutable
def f(s: str) -> None:
    s[0] = "x"
