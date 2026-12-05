# error: 18:11: this call of get binds T to int | str, which its parameter x
# A generic method's T | None with T bound to a union: only a generic function's call
# converts it.
class Box:
    def get[T](self, x: T | None, d: T) -> T:
        if x is None:
            return d
        return x


def u(n: int) -> int | str:
    if n > 1:
        return n
    return "a"


def main() -> None:
    print(Box().get(u(2), u(0)))


if __name__ == "__main__":
    main()
