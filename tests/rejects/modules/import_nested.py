# error: 4:9: an import inside a function must be a statement of the function
def twice(n: int) -> int:
    if n > 0:
        from lib import helpers
        return helpers.double(n)
    return 0


def main() -> None:
    print(twice(1))


if __name__ == "__main__":
    main()
