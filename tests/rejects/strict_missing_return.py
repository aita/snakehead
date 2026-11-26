# error: 2:1: function f needs a return annotation
def f(x: int):
    return x


def main() -> None:
    print(f(1))


if __name__ == "__main__":
    main()
