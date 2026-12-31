# SPDX-License-Identifier: MIT
# pedantic_test: --pedantic=off
# pedantic_test: --pedantic=off --pedantic
# pedantic_test: --always-raises-warnings=off
# build(pedantic=True) in the project file, which the command line overrides


def main() -> None:
    n = 3
    try:
        print(n % 0)
    except ZeroDivisionError:
        print("zero")


if __name__ == "__main__":
    main()
