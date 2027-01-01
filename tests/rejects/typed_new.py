# error: 4:17: __new__ is not supported in typed code
# SPDX-License-Identifier: MIT
class K:
    def __new__(cls) -> "K":
        return object.__new__(cls)


def main() -> None:
    print(K())


if __name__ == "__main__":
    main()
