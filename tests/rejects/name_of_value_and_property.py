# error: 7:5: x is a value of the class A (line 7) and a property of it (line 4): not supported yet, give one of them another name
class A:
    @property
    def x(self) -> str:
        return "p"

    x = "v"


def main() -> None:
    print(A().x)


if __name__ == "__main__":
    main()
