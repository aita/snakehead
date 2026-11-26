# error: 8:18: a list[int] spread into parameters taken by position: its length is known only when the program runs (only *args may take it)
def point(x: int, y: int) -> int:
    return x + y


def main() -> None:
    xs = [1, 2]
    print(point(*xs))
