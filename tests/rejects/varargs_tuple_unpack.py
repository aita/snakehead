# error: 3:5: unpacking a tuple[int, ...] is not supported: its length is known only when the program runs (index it)
def f(*xs: int) -> int:
    a, b = xs
    return a + b


def main() -> None:
    print(f(1, 2))
