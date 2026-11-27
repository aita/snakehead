# error: 11:5: B.__init__ calls super().__init__(...) only on some paths or not at all, which the dataclass A above it does not support yet: call it once at the top level
from dataclasses import dataclass


@dataclass
class A:
    v: int


class B(A):
    def __init__(self, flag: bool) -> None:
        self.w = 2
        if flag:
            super().__init__(1)


def main() -> None:
    print(B(True).w)


if __name__ == "__main__":
    main()
