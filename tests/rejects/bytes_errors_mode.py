# error: 3:34: errors='surrogateescape' is not supported yet (Snakehead has 'strict', 'ignore', 'replace' and 'backslashreplace')
def main() -> None:
    print(b"abc".decode("utf-8", "surrogateescape"))


if __name__ == "__main__":
    main()
