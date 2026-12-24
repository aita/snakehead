# error: 2:1: a type alias with type parameters (type Name[T] = ...) is not supported yet
type P[T] = tuple[T, T]


def f(x: P[int]) -> None:
    print(x)
