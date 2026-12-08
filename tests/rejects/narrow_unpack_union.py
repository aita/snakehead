# error: 7:15: unsupported operand types float | int and int
def main() -> None:
    xs: list[int | float] = [1.5]
    x: int | float = 3
    if isinstance(x, int):
        x, y = xs[0], 2
        print(x * 2, y)
