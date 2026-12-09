"""str.expandtabs() takes a C int, as CPython's: past its range an OverflowError."""


def main() -> None:
    try:
        print("a\tb".expandtabs(2**63 - 1))
    except OverflowError as e:
        print("OverflowError", e)
    try:
        print("ab".expandtabs(-2**31 - 1))
    except OverflowError as e:
        print("OverflowError", e)
    print(repr("a\tb".expandtabs(-2**31)))


main()
