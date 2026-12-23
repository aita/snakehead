# error: 19:11: printing a F is not supported yet
"""A dataclass whose field's class has no __repr__: CPython's text has the object's address."""
from dataclasses import dataclass


class K:
    def __init__(self, n: int) -> None:
        self.n = n


@dataclass
class F:
    k: K


def main() -> None:
    f = F(K(1))
    print(f.k.n)
    print(f)


if __name__ == "__main__":
    main()
