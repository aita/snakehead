# expect: AssertionError: a value changed between the tests of its type: none of them holds
"""Tests of a field that leave no other type, with a call between them that changes it: mypy takes the end of the function
for unreachable, and CPython returns None from a function of a str. Snakehead stops there (SPEC.md 4.3 row 10a)."""


class Node:
    def __init__(self, v: int | str) -> None:
        self.v = v

    def flip(self) -> None:
        self.v = 1

    def kind(self) -> str:
        if isinstance(self.v, int):
            return "int"
        self.flip()
        if isinstance(self.v, str):
            return "str"


def main() -> None:
    print(Node("a").kind())


if __name__ == "__main__":
    main()
