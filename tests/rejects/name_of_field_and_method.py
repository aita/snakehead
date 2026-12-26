# error: 7:5: x is a field of the class A (line 5) and a method of it (line 7): not supported (rename one)
# an object's field hides the method in CPython
class A:
    def __init__(self) -> None:
        self.x = 1

    def x(self) -> int:
        return 7


def main() -> None:
    print(A().x)


if __name__ == "__main__":
    main()
