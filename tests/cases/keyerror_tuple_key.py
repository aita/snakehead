"""A tuple KeyError key is kept as the key, not as its repr text: str(e) and repr(e) show the
tuple."""


def main() -> None:
    d: dict[tuple[int, int], int] = {(1, 2): 1}
    try:
        print(d[(2, 1)])
    except KeyError as e:
        print(str(e))
        print(repr(e))
    d3: dict[tuple[int, str, bool], int] = {(1, "a", True): 1}
    try:
        print(d3[(1, "b", False)])
    except KeyError as e:
        print(str(e))
        print(repr(e))


if __name__ == "__main__":
    main()
