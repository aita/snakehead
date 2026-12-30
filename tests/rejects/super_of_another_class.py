# error: 13:16: super() is supported only as super().__init__() in __init__ and super().m(...) in a method
class A:
    def name(self) -> str:
        return "A"


class B(A):
    pass


class C(B):
    def name(self) -> str:
        return super(B, self).name() + "C"


def main() -> None:
    print(C().name())


if __name__ == "__main__":
    main()
