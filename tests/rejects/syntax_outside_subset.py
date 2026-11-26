# error: 5:11: invalid syntax (or syntax outside the subset)
def f(x: int) -> int:
    try:
        x += 1
    except* ValueError:
        return 0
    return 1
