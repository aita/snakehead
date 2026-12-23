# error: 5:29: passes twice a type made from its own type parameter T


def pair[T](x: T, n: int) -> int:
    return 0 if n == 0 else twice((x, x), n - 1)


def twice[U](x: U, n: int) -> int:
    return pair(x, n) + 1


print(pair(1, 3))
