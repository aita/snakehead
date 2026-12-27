# error: 7:13: expected tuple[int, ...], got tuple[int, str]
def total(t: tuple[int, ...]) -> int:
    return sum(t)


t = (1, "a")
print(total(t))
