# error: 8:5: the method x of B has the name of a field of its base class A (line 4): not supported yet (give one of them another name)
class A:
    def __init__(self) -> None:
        self.x = 1


class B(A):
    def x(self) -> int:
        return 7


def main() -> None:
    print(B())


if __name__ == "__main__":
    main()
