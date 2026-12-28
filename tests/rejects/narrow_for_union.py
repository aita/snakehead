# error: 5:19: unsupported operand types float | int and int: arithmetic on a union of int and float is not supported by Snakehead
def f(xs: list[int | float], x: int | float) -> None:
    if isinstance(x, int):
        for x in xs:
            print(x * 2)
