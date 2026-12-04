# error: 4:31: a default value must be a constant: a mutable default (a list, dict or set) is one object CPython makes when the def runs and every call shares
"""A dict default: the error says why, as for a list."""

def count(d: dict[str, int] = {}) -> int:
    return len(d)


def main() -> None:
    print(count())


if __name__ == "__main__":
    main()
