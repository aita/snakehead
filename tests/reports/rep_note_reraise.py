"""A KeyError caught, given a note and raised again by a bare raise: its frames and its note."""


def f(d: dict[str, int], k: str) -> int:
    return d[k]


def g(d: dict[str, int]) -> int:
    try:
        return f(d, "x")
    except KeyError as e:
        e.add_note("while looking up x")
        raise


def main() -> None:
    d: dict[str, int] = {}
    print(g(d))


if __name__ == "__main__":
    main()
