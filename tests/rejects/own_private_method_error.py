# error: 12:11: dir() is not supported yet
import random


class D(random.Random):
    def _state(self) -> int:
        return 1


def main() -> None:
    print(D()._state())
    print(dir(1))


main()
