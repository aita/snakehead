# error: 7:5: a generic exception class's own __str__ is not supported by Snakehead yet
class Tagged[T](Exception):
    def __init__(self, v: T) -> None:
        super().__init__()
        self.v = v

    def __str__(self) -> str:
        return "tagged"


def main() -> None:
    try:
        raise Tagged[int](3)
    except Tagged as e:
        print(str(e))


if __name__ == "__main__":
    main()
