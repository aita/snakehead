# error: 4:1: statements at module level are not supported
TABLE: dict[str, int] = {}
# a store into a variable's item is a statement of its own: not supported yet at module level
TABLE["k"] = 1


def main() -> None:
    print(len(TABLE))


if __name__ == "__main__":
    main()
