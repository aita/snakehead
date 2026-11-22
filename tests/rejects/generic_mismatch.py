# error: 7:19: expected int, got str
def same[T](a: T, b: T) -> T:
    return a


def main() -> None:
    print(same(1, "a"))
