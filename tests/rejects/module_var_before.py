# error: 3:5: module variable X is used before it is assigned
# CPython raises NameError here
Y = X + 1
X = 1


def main() -> None:
    print(Y)


if __name__ == "__main__":
    main()
