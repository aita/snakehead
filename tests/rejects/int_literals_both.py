# error: 13:12: expected list[int], got list[float] (ys holds int literals alone, and line 12 makes it a list[float]: give it a hint
def floats(a: list[float]) -> float:
    return a[0]


def ints(a: list[int]) -> int:
    return a[0]


ys = [0, 1]
print(len(ys))
print(floats(ys))
print(ints(ys))
