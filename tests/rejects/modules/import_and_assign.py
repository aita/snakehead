# error: 3:5: helpers is both imported and assigned in twice
def twice(n: int) -> int:
    from lib import helpers
    helpers = 3
    return helpers + n


def main() -> None:
    print(twice(1))


if __name__ == "__main__":
    main()
