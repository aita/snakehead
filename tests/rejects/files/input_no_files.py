# error: 7:11: input(): this build has no files
"""input() in a build without files; print()'s flush= is still there."""


def main() -> None:
    print("name:", flush=True)
    print(input())


if __name__ == "__main__":
    main()
