# error: 18:5: using the with target after the block is not supported yet
from types import TracebackType


class Res:
    def __init__(self) -> None:
        self.n = 1

    def __enter__(self) -> "Res":
        return self

    def __exit__(self, exc_type: type[BaseException] | None, exc: BaseException | None,
                 tb: TracebackType | None) -> None:
        pass


def main() -> None:
    with Res() as r:
        print(1)
    print(r.n)


if __name__ == "__main__":
    main()
