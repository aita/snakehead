# error: 8:18: a list[str] spread into *args, whose items are of type int
def total(*xs: int) -> int:
    return sum(xs)


def main() -> None:
    names = ["a", "b"]
    print(total(*names))
