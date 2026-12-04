# error: 9:9: the base classes of B have no method jump (CPython raises AttributeError)
class A:
    def run(self) -> None:
        print("run")


class B(A):
    def run(self) -> None:
        super().jump()


def main() -> None:
    B().run()


if __name__ == "__main__":
    main()
