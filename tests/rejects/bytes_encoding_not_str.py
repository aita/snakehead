# error: 4:24: str.encode() argument 'encoding' must be str, not int (CPython raises TypeError)
def main() -> None:
    enc = 8
    print("abc".encode(enc))


if __name__ == "__main__":
    main()
