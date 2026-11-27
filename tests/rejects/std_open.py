# error: 6:10: open() is not supported: use the engine's platform API for files and storage
"""open(): no files."""


def main() -> None:
    with open("save.txt") as f:
        print(f.read())


if __name__ == "__main__":
    main()
