"""A dataclass hashed by its fields, in a program without a union: its hash needs <variant> in the module form."""

from dataclasses import dataclass


@dataclass(unsafe_hash=True)
class P:
    a: int
    b: int


def main() -> None:
    d = {P(1, 2): 3}
    print(P(1, 2) in d, d[P(1, 2)])


if __name__ == "__main__":
    main()
