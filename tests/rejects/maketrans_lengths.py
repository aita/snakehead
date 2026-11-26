# error: 3:12: the first two maketrans arguments must have equal length
def f() -> dict[int, int]:
    return str.maketrans("ab", "c")
