# error: 8:9: local variable Box is used before it is assigned
class Box[T]:
    def __init__(self, v: T) -> None:
        self.v = v


def main() -> None:
    b = Box[int](1)
    print(b.v)
    Box = 3
    print(Box)


if __name__ == "__main__":
    main()
