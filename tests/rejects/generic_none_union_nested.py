# error: 15:11: this call of pair binds T to int | str, which its result
# A generic function's T | None nested in another type, with T bound to a union: the call
# converts only a parameter or result that is T | None itself.
def pair[T](x: T | None, n: int) -> tuple[T | None, int]:
    return (x, n)


def u(n: int) -> int | str:
    if n > 1:
        return n
    return "a"


def main() -> None:
    print(pair(u(2), 1))


if __name__ == "__main__":
    main()
