# error: 7:14: iterating a tuple whose items have no one type (int, str): the loop variable needs one; write the items as a list of a declared type (CPython would run it)
# A tuple display of items of different types has no type for the loop variable; a list
# of a declared type (xs: list[int | str] = [1, "a"]) is the way to write it.


def main() -> None:
    for x in (1, "a"):
        print(x)


if __name__ == "__main__":
    main()
