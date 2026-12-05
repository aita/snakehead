# error: 8:12: except needs an exception class (a class derived from BaseException)
class Point:
    pass

def f(xs: list[int]) -> int:
    try:
        return xs[0]
    except Point:
        return 0
