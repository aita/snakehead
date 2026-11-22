# error: 3:9: a lambda needs a known type: assign it to an annotated variable (f: Callable[[int], int] = lambda x: ...) or pass it as an argument
def f() -> None:
    g = lambda x: x
    print(g(1))
