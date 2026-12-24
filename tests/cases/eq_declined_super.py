# SPDX-License-Identifier: MIT
# An __eq__ that returns what the one above it answers: a NotImplemented of that one is its own too.
class Draft:
    def __init__(self, n: int | None) -> None:
        self.n = n

    def __eq__(self, other: object) -> bool:
        if not isinstance(other, Draft) or self.n is None:
            return NotImplemented
        return self.n == other.n


class Named(Draft):
    def __eq__(self, other: object) -> bool:
        return super().__eq__(other)


def main() -> None:
    a, b = Named(None), Named(1)
    print(a == a, a != a, a == b, b == a, a in [a], [a].index(a))


main()
