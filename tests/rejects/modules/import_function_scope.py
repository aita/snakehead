# error: 10:12: unknown name helpers
def twice(n: int) -> int:
    from lib import helpers

    return helpers.double(n)


def thrice(n: int) -> int:
    # the import in twice binds helpers there only
    return helpers.double(n) + n


def main() -> None:
    print(twice(1), thrice(1))


if __name__ == "__main__":
    main()
