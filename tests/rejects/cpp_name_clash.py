# error: 6:1: two definitions have the C++ name Foo_: rename one
def _Foo() -> int:
    return 1


def Foo_() -> int:
    return 2


def main() -> None:
    print(_Foo(), Foo_())


if __name__ == "__main__":
    main()
