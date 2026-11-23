# error: 2:1: only plain parameters are supported yet (no /, *, *args, **kwargs)
def f(*, a: int) -> int:
    return a


def main() -> None:
    print(f(a=1))


if __name__ == "__main__":
    main()
