# error: 10:1: main() reads module variable B, which is assigned only later
A = 1


def main() -> None:
    print(A, B)


# the guard's call runs here, before B is assigned: CPython raises NameError in main()
if __name__ == "__main__":
    main()
B = 2
