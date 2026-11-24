# expect: ValueError: list.index(x): x not in list
from dataclasses import dataclass


@dataclass
class P:
    v: int


def main() -> None:
    ps = [P(1)]
    xs = ["a"]
    print(ps.index(P(1)), xs.index("a"))
    print(xs.index("b"))


if __name__ == "__main__":
    main()
