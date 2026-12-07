"""A KeyError a try passes on (its clause takes IndexError): f's frame, g's and main's once each,
also in the release profile, where f and g are inlined into main (review)."""


def f(d: dict[str, int], k: str) -> int:
    return d[k]


def g(d: dict[str, int]) -> int:
    try:
        return f(d, "x")
    except IndexError:
        return 0


def main() -> None:
    d: dict[str, int] = {}
    print(g(d))


if __name__ == "__main__":
    main()
