# error: 7:12: expected tuple[Any, ...], got tuple[int, list[int]]
def size(t: tuple[object, ...]) -> int:
    return len(t)


t = (1, [2])
print(size(t))
