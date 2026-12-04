# error: 12:24: super() inside a generator expression is not supported (CPython raises TypeError: the generator is a function of its own); use a list comprehension
class A:
    def size(self) -> int:
        return 3


class B(A):
    def size(self) -> int:
        return 4

    def total(self) -> int:
        return sum(x + super().size() for x in range(2))


def main() -> None:
    print(B().total())


if __name__ == "__main__":
    main()
