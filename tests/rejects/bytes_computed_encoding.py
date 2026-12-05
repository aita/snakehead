# error: 4:24: the encoding must be a str literal here (the codec is chosen when compiling)
def main() -> None:
    enc = "utf-8"
    print("abc".encode(enc))


if __name__ == "__main__":
    main()
