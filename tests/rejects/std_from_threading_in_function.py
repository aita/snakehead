# error: 6:27: module threading has no name Timer
"""from threading import Timer inside a function."""


def main() -> None:
    from threading import Timer

    print(Timer)


if __name__ == "__main__":
    main()
