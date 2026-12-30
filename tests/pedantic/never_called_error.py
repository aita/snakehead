# SPDX-License-Identifier: MIT
# The warning is given before the error of a program that does not compile, which it may explain


class Held:
    def __init__(self) -> None:
        self.items: list[int] = []

    def put(self, item):
        self.items.append(item)


def main() -> None:
    h = Held()
    h.puts(3)
    print(len(h.items))


if __name__ == "__main__":
    main()
