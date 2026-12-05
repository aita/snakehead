# error: 3:34: errors='ignore' is not supported yet (only 'strict', the default: an error raises)
def main() -> None:
    print(b"abc".decode("utf-8", "ignore"))


if __name__ == "__main__":
    main()
