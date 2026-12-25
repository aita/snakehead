# error: 3:10: the alias B names A, which names it: a recursive type alias is not supported
type A = list[B]
type B = A | int


def f(x: B) -> None:
    print(x)


f(1)
