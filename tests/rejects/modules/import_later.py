# error: 3:12: helpers is imported later in this function (line 4)
def twice(n: int) -> int:
    return helpers.double(n)
    from lib import helpers


def main() -> None:
    print(twice(1))


if __name__ == "__main__":
    main()
