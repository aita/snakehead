# error: 3:21: print()'s sep must be a str or None
def main() -> None:
    print(1, 2, sep=0)


if __name__ == "__main__":
    main()
