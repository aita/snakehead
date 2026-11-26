# error: 3:5: a tuple cannot be changed
def f(*xs: int) -> int:
    xs[0] = 2
    return xs[0]


def main() -> None:
    print(f(1))
