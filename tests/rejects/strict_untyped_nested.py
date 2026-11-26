# error: 3:11: parameter x needs a type annotation
def f() -> int:
    def g(x):
        return x
    return 1


def main() -> None:
    print(f())


if __name__ == "__main__":
    main()
