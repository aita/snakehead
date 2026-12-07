# error: 3:25: the encoding's name holds a NUL (CPython raises ValueError: embedded null character)
def main() -> None:
    print(b"abc".decode("utf\x008"))


if __name__ == "__main__":
    main()
