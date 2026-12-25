# error: 13:14: P() accepts 0 positional sub-patterns (its __match_args__)
from dataclasses import dataclass


@dataclass(match_args=False)
class P:
    x: int
    y: int


def main() -> None:
    match P(1, 2):
        case P(a, b):
            print(a, b)


main()
