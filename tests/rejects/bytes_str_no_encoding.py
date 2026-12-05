# error: 3:17: string argument without an encoding (CPython raises TypeError): write bytes(s, "utf-8") or s.encode()
def main() -> None:
    print(bytes("abc"))


if __name__ == "__main__":
    main()
