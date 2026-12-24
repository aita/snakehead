# error: 6:10: open(): this build has no files (files and storage come from a host API, a stub named in snakehead.build; build(files=True) in snakehead.build gives a program that runs under a host files of its own)
"""open() in a build without files."""


def main() -> None:
    with open("save.bin", "rb") as f:
        print(f.read())


if __name__ == "__main__":
    main()
