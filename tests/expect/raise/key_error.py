# expect: KeyError: 'zz'
# expect-line: 9
# expect-cpython: KeyError
"""raise KeyError(k) in a user program: CPython prints the argument's repr, and so does Snakehead."""


def lookup(d: dict[str, int], k: str) -> int:
    if k not in d:
        raise KeyError(k)
    return d[k]


def main() -> None:
    d = {"a": 1}
    print(lookup(d, "a"))
    print(lookup(d, "zz"))


if __name__ == "__main__":
    main()
