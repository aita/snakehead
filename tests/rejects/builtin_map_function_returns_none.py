# error: 7:18: map() of a function that returns None is not supported
def show(x: int) -> None:
    print(x)


def main() -> None:
    for _ in map(show, [1, 2]):
        pass
