# error: 4:34: bytes.decode() argument 'errors' must be str, not bytes (CPython raises TypeError)
def main() -> None:
    errors = b"strict"
    print(b"abc".decode("utf-8", errors))


if __name__ == "__main__":
    main()
