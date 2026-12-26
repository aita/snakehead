# error: 6:5: x is a value of the class A (line 4) and a method of it (line 6): not supported yet, give one of them another name
# mypy: no-redef; CPython keeps the later
class A:
    x: int = 1

    def x(self) -> int:
        return 7


def main() -> None:
    print(A().x())


if __name__ == "__main__":
    main()
