# error: 3:9: multiple starred expressions in assignment
def f(xs: list[int]) -> None:
    *a, *b = xs
