# error: 9:14: expected list[float], got list[int]
def floats(a: list[float]) -> float:
    return a[0]


n = len("abc")
ys = [0]
ys.append(n)
print(floats(ys))
