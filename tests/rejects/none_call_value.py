# error: 3:20: this call returns None, which is not a value
def f(xs: list[int]) -> None:
    print(len(xs), xs.remove(1), len(xs))
