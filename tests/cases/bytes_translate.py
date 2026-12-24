"""bytes.translate, bytearray.translate and maketrans: a table, bytes to delete, None, and the ValueErrors."""
def attempt(table: bytes, data: bytes) -> None:
    try:
        print(data.translate(table))
    except ValueError as e:
        print("ValueError", e)
def pair(a: bytes, b: bytearray) -> None:
    try:
        print(len(bytes.maketrans(a, b)))
    except ValueError as e:
        print("ValueError", e)
def main() -> None:
    t = bytes.maketrans(b"abc", b"xyz")
    print(b"aabbcc".translate(t), b"abcd".translate(None, b"bd"), b"abcd".translate(t, delete=b"a"))
    b = bytearray(b"abc\x00\xff")
    print(b.translate(t), b, b.translate(None), b.translate(bytearray(t), b"\xff"))
    attempt(t[:255], b"")
    attempt(t, b"")
    pair(b"ab", bytearray(b"x"))
    pair(b"aa", bytearray(b"xy"))
    u = bytearray.maketrans(b"aa", b"xy")
    print(isinstance(u, bytes), b"aba".translate(u))
main()
