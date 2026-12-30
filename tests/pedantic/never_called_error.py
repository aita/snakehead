# SPDX-License-Identifier: MIT
# The warning is given before the error of a program that does not compile, which it may explain


class Held:
    def __enter__(self):
        return self

    def __exit__(self, kind, error, trace):
        return None


def main() -> None:
    with Held() as h:
        print(h is not None)


if __name__ == "__main__":
    main()
