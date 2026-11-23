# error: 9:5: __exit__ may use only its exception argument yet
from types import TracebackType


class Quiet:
    def __enter__(self) -> "Quiet":
        return self

    def __exit__(self, exc_type: type[BaseException] | None, exc: BaseException | None,
                 tb: TracebackType | None) -> None:
        if tb is not None:
            print("traceback")


def main() -> None:
    with Quiet():
        print(1)


if __name__ == "__main__":
    main()
