# error: 4:5: bytes has no method append (a bytes cannot be changed; a bytearray can)
def main() -> None:
    b = b"abc"
    b.append(1)
    print(b)


if __name__ == "__main__":
    main()
