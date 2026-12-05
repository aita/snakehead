# error: 3:11: unsupported operand types bytes and str
def main() -> None:
    print(b"abc" + "d")


if __name__ == "__main__":
    main()
