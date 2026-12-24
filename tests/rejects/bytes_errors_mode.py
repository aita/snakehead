# error: 3:34: errors='xmlcharrefreplace' is not supported yet (Snakehead has 'strict', 'ignore', 'replace', 'backslashreplace', 'surrogateescape' and 'surrogatepass')
def main() -> None:
    print(b"abc".decode("utf-8", "xmlcharrefreplace"))


if __name__ == "__main__":
    main()
