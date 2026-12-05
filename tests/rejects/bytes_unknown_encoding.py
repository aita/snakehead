# error: 4:20: unknown encoding: utf-16 (CPython raises LookupError; the encodings are utf-8, ascii and latin-1 yet)
def main() -> None:
    s = "abc"
    print(s.encode("utf-16"))


if __name__ == "__main__":
    main()
