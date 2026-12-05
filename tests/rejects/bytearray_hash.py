# error: 4:11: a bytearray is unhashable (CPython: TypeError: unhashable type: 'bytearray'): hash bytes(b)
def main() -> None:
    ba = bytearray(b"abc")
    print(hash(ba))


if __name__ == "__main__":
    main()
