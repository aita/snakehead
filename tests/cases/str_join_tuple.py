"""str.join of a tuple: `*args`, a tuple[str, ...], one written out."""


def listed(first: str, *rest: str) -> str:
    return ",".join(rest) + "".join(("<", first, ">")) + "-".join((first,)) + "+".join((*rest, "z"))


def joined(t: tuple[str, ...]) -> str:
    return "+".join(t) or "(none)"


def main() -> None:
    print(listed("a", "b", "c"), listed("é"))
    print(joined(("1", "2")), joined(()))


if __name__ == "__main__":
    main()
