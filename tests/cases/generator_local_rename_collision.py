"""A generator's locals are fields of its frame: two variables of one name and different types
get distinct fields, renamed to a name no other variable of the generator has (the second
`e` was renamed `e_1`, the user's own `e_1` of the same type shared its field, and writing one
overwrote the other)."""
from collections.abc import Iterator


def steps(words: list[str]) -> Iterator[str]:
    for w in words:
        try:
            yield str(int(w))
        except ValueError as e:
            yield "value " + str(e)
        try:
            yield str({"a": 1}[w])
        except KeyError as e:
            e_1 = KeyError("mine")
            yield "key " + str(e) + " " + str(e_1)


def main() -> None:
    for s in steps(["1", "a", "b"]):
        print(s)


main()
