# error: 3:5: __format__ must be `def __format__(self, spec: str) -> str`
class Price:
    def __format__(self, spec: int) -> str:
        return "price"


def main() -> None:
    print(f"{Price()}")


if __name__ == "__main__":
    main()
