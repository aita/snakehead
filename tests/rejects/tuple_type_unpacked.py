# error: 2:10: a tuple type with items unpacked in it (*tuple[T, ...]) is not supported yet: write tuple[A, B] of a fixed length, or tuple[T, ...]
def f(t: tuple[int, *tuple[str, ...]]) -> int:
    return t[0]


print(f((1, "a", "b")))
