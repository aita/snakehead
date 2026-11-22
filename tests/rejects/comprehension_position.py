# error: 3:11: a list comprehension is supported as the whole value of an assignment or a return yet
def f(xs: list[int]) -> None:
    print([x * 2 for x in xs])
