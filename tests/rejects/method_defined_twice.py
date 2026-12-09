# error: 6:5: m is defined twice in class C (first on line 3)
class C:
    def m(self) -> int:
        return 1

    def m(self) -> int:
        return 2


def main() -> None:
    print(C().m())


if __name__ == "__main__":
    main()
