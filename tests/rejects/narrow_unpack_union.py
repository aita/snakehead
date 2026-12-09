# error: 7:15: unsupported operand types float | int and int: arithmetic on a union of int and float is not supported by Snakehead
def main() -> None:
    xs: list[int | float] = [1.5]
    x: int | float = 3
    if isinstance(x, int):
        x, y = xs[0], 2
        print(x * 2, y)
