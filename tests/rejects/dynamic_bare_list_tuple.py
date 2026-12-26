# error: 7:12: expected list[Any], got tuple[int, int]
# snakehead: dynamic
def size(xs: list) -> int:
    return len(xs)


print(size((1, 2)))
