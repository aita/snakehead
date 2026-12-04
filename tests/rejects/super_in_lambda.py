# error: 12:40: super() inside a nested function or lambda is not supported
from collections.abc import Callable


class A:
    def name(self) -> str:
        return "a"


class B(A):
    def name(self) -> str:
        f: Callable[[], str] = lambda: super().name()
        return f()


def main() -> None:
    print(B().name())


if __name__ == "__main__":
    main()
