# error: 4:20: unknown encoding: utf-16 (Snakehead supports utf-8, ascii and latin-1, by any of CPython's names for them; a name given when the program runs is looked up then)
def main() -> None:
    s = "abc"
    print(s.encode("utf-16"))


if __name__ == "__main__":
    main()
