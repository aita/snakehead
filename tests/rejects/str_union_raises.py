# error: 18:15: a union or a `T | None` holding a Base is printed by the runtime, which cannot see the exception Base.__str__ may raise
class Bad(Exception):
    pass


class Base:
    def __repr__(self) -> str:
        return "Base()"


class Loud(Base):
    def __str__(self) -> str:
        raise Bad()


def show(x: Base | None) -> None:
    try:
        print(x)
    except Bad:
        print("bad")


def main() -> None:
    show(Loud())


if __name__ == "__main__":
    main()
