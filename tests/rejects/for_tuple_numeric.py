# error: 7:14: iterating a tuple whose items have no one type (int, float): the loop variable needs one; write the items as a list of a declared type (CPython would run it)
# The items are not converted to a common type: CPython prints each as it is (1, 2.5), so a
# loop variable of the one type would print differently.


def main() -> None:
    for x in (1, 2.5):
        print(x)


if __name__ == "__main__":
    main()
