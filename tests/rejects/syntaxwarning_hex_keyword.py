# error: 4:13: invalid hexadecimal literal (a SyntaxWarning in CPython before a keyword)
# cpython: SyntaxWarning
def masks(xs: list[int]) -> list[int]:
    return [0x1for x in xs]
