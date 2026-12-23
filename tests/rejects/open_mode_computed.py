# error: 7:10: open()'s mode is not known when compiling
"""open() with a mode that is no literal: the class of the file is not known."""


def main() -> None:
    mode = "r" + "b"
    with open("save.bin", mode) as f:
        print(f.read())


if __name__ == "__main__":
    main()
