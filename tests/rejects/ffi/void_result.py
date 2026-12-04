# error: 6:14: expected int, got None
from _mod import ffi, lib


def main() -> None:
    x: int = lib.reset()
    print(x)


if __name__ == "__main__":
    main()
