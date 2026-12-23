# error: 5:33: passes deep an ever larger type


def deep(x, n: int) -> int:
    return 0 if n == 0 else 1 + deep([x], n - 1)


print(deep(1, 3))
