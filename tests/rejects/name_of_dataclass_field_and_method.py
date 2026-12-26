# error: 9:5: x is a field of the class A (line 7) and a method of it (line 9): not supported yet, give one of them another name
from dataclasses import dataclass


@dataclass
class A:
    x: int

    def x(self) -> int:
        return 7


def main() -> None:
    print(A(1))


if __name__ == "__main__":
    main()
