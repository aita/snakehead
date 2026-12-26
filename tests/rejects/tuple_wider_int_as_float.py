# error: 7:12: expected tuple[float, ...], got tuple[int, int]
def mean(xs: tuple[float, ...]) -> float:
    return sum(xs) / len(xs)


pair = (1, 2)
print(mean(pair))
