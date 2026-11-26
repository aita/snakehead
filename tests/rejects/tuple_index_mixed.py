# error: 4:13: a tuple of items of different types is indexed only by a constant here
def f(i: int) -> None:
    t = (1, "a")
    print(t[i])
