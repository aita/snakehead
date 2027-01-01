# SPDX-License-Identifier: MIT
# pedantic_test: --config=lints.always-raises="warn"
# A tag that is a warning by default and an error with --pedantic; the tags of what CPython does otherwise stay
# warnings


def half(x: int) -> float:
    try:
        return x // 0
    except ZeroDivisionError:
        return 1 << -1  # snakehead: ignore[always-raises, cpython-diff]


def main() -> None:
    x: float = 2
    print(half(3), x)


if __name__ == "__main__":
    main()
