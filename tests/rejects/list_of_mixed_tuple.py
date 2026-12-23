# error: 3:16: expected int, got str
def f(t: tuple[int, str]) -> None:
    print(list(t))
