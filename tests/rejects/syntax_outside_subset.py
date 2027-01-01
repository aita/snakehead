# error: 2:16: invalid syntax (or syntax outside the subset)
def f(*values: *tuple[int, ...]) -> int:
    return 1
