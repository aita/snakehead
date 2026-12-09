# error: 12:5: area is defined twice in class Box (first on line 9)
from dataclasses import dataclass


@dataclass
class Box:
    w: int

    def area(self) -> int:
        return self.w

    def area(self) -> int:
        return self.w * self.w


def main() -> None:
    print(Box(2).area())


if __name__ == "__main__":
    main()
