# error: 5:15: unsupported operand types float | int and int: arithmetic on a union of int and float is not supported by Snakehead
def f(x: int | float, v: int | float) -> None:
    if isinstance(x, int):
        x: int | float = v
        print(x * 2)
