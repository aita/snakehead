# error: 15:7: dict keys and set elements must be int, float, str, bool
def uniq[T](xs: list[T]) -> int:
    s: set[T] = set()
    for x in xs:
        s.add(x)
    return len(s)


def twice[T](xs: list[T]) -> int:
    return uniq(xs) + uniq(xs)


print(uniq([1, 1]))
print(uniq(["a"]))
print(twice([[1], [2]]))
