# error: 7:11: too many arguments (1 given, 0 expected): the parameters after * are passed only by keyword
def window(*, width: int) -> int:
    return width


def main() -> None:
    print(window(3))
