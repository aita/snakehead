# error: 6:16: this call returns None, which is not a value
def f(xs: list[int]) -> None:
    xs.append(1)

def g(xs: list[int]) -> str:
    return str(f(xs))
