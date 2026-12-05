# error: 4:5: a bytes cannot be changed (CPython: TypeError); a bytearray can
def main() -> None:
    b = b"abc"
    b[0:1] = b"x"
    print(b)


if __name__ == "__main__":
    main()
