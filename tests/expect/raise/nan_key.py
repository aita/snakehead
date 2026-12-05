# expect: ValueError
# expect-line: 9
"""A nan key raises ValueError (Snakehead's own: CPython looks the nan up by its object), which
`except KeyError` does not catch (review)."""


def drop(d: dict[float, int], k: float) -> None:
    try:
        del d[k]
    except KeyError:
        print("KeyError")


def main() -> None:
    d: dict[float, int] = {1.0: 1}
    drop(d, float("nan"))


if __name__ == "__main__":
    main()
