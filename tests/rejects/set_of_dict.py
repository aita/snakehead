# error: 6:18: set() of a dict[str, int] is not supported yet
"""set() of a dict: its keys, in CPython; not supported here (loop over it)."""

def main() -> None:
    d: dict[str, int] = {"a": 1}
    print(sorted(set(d)))


if __name__ == "__main__":
    main()
