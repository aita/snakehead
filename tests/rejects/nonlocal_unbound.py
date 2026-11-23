# error: 3:5: nonlocal total: no variable total assigned before this function
def f() -> int:
    def add() -> None:
        nonlocal total
        total += 1
    total = 0
    add()
    return total
