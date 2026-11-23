# error: 9:5: __exit__ must take (exc_type, exc, tb)
from types import TracebackType


class Quiet:
    def __enter__(self) -> "Quiet":
        return self

    def __exit__(self, exc_type: type[BaseException] | None, exc: BaseException | None) -> None:
        print("exit")


def main() -> None:
    with Quiet():
        print(1)


if __name__ == "__main__":
    main()
