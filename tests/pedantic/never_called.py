# SPDX-License-Identifier: MIT
# pedantic_test: --config=lints.never-called="error"
# pedantic_test: --config=lints.never-called="off"
# A function without hints that nothing calls is not compiled: a warning for each, which --pedantic leaves one


def meant(a):  # snakehead: ignore[never-called]
    return a


def unused(a, b):
    return a + b


class Shape:
    size = 1

    def side(self, k):
        return k


def hinted(a: int) -> int:
    return a


def main() -> None:
    print(Shape().size)


if __name__ == "__main__":
    main()
