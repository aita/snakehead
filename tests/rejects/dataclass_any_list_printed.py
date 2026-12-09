# error: 8:5: Batch, printed, has a field of Any (a list[Any]): narrow the field before printing the class
from dataclasses import dataclass
from typing import Any


@dataclass
class Batch:
    items: list[Any]


def main() -> None:
    print(Batch([1, "a"]))


if __name__ == "__main__":
    main()
