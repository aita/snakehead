# error: 3:20: unpacking a str is rejected by mypy --strict (str-unpack)
def f(s: str) -> str:
    first, *rest = s
    return first
