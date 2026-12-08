# error: 3:21: int(s, 1): base must be 0, or 2 to 36
def main() -> None:
    print(int("10", 1))


if __name__ == "__main__":
    main()
