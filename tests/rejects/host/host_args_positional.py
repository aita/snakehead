# error: 6:11: too many arguments (2 given, 1 expected): the parameters after * are passed only by keyword
from controls import clamp


def main() -> None:
    print(clamp(1, 2))
