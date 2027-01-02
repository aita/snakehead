# error: 10:14: expected list[float], got list[int]
def floats(a: list[float]) -> float:
    return a[0]


def zeros():
    return [0, 0]


print(floats(zeros()))
