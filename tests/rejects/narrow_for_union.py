# error: 5:19: unsupported operand types float | int and int
def f(xs: list[int | float], x: int | float) -> None:
    if isinstance(x, int):
        for x in xs:
            print(x * 2)
