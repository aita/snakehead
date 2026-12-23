"""A set of strs printed: CPython's order changes from run to run (once per build)."""


def main() -> None:
    s = {"a", "b"}
    print(s, {1, 2})
    print(f"{[s]}")
    print(sorted(s))


main()
