# error: 6:10: open() is not supported: files and storage come from a host API, a stub named in snakehead.build
"""open(): no files."""


def main() -> None:
    with open("save.txt") as f:
        print(f.read())


if __name__ == "__main__":
    main()
