# error: 13:14: a union or a `T | None` holding a Price is formatted by the runtime, which does not call __format__
class Price:
    def __repr__(self) -> str:
        return "Price()"


class Euro(Price):
    def __format__(self, spec: str) -> str:
        return "euro"


def show(x: Price | int) -> None:
    print(f"{x}")


def main() -> None:
    show(Euro())


if __name__ == "__main__":
    main()
