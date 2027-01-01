# SPDX-License-Identifier: MIT
# pedantic_test: --config=lints.cpython-diff="warn"
# pedantic_test: --config=lints.cpython-diff="off" --config=lints.cpython-may-diff="warn" --config=lints.always-raises="error"
# [lints] of the project file: a tag's own mode there wins over --pedantic too, and the command line over it


def depth(n: int) -> int:
    return 0 if n == 0 else 1 + depth(n - 1)


def main() -> None:
    x: float = 2
    print(x, depth(3))
    try:
        print(1 % 0)
    except ZeroDivisionError:
        print("zero")


if __name__ == "__main__":
    main()
