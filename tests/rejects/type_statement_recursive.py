# error: 2:15: the alias T names itself: a recursive type alias is not supported
type T = list[T] | int


def f(x: T) -> None:
    print(x)


f(1)
