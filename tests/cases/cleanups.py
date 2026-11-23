"""A fault in a cleanup on the way out of another fault: the second replaces the first, which
the report names as its context ("During handling of the above exception"), as CPython does.
Cleanups that do not fault run as usual first."""


def outer(xs: list[int], zero: int) -> None:
    try:
        inner(xs)
    finally:
        print("outer cleanup", 10 // zero)


def inner(xs: list[int]) -> None:
    try:
        print(xs[5])
    finally:
        print("inner cleanup", len(xs))


def main() -> None:
    try:
        print("calm", 7 // 1)
    finally:
        print("calm cleanup")
    outer([1, 2], 0)


if __name__ == "__main__":
    main()
