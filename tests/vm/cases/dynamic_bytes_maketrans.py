# snakehead: mode=python
# bytes.maketrans() and bytearray.maketrans() of dynamic code
def table(kind, *args):
    return kind.maketrans(*args)


def tries(what):
    try:
        return what()
    except (TypeError, ValueError) as e:
        return type(e).__name__, str(e)


t = table(bytes, b"abc", b"xyz")
print(type(t).__name__, len(t), t[97:100], t[:3])
print(b"aabbccd".translate(t), bytearray(b"cab").translate(t))
print(table(bytearray, bytearray(b"a"), b"b") == bytes.maketrans(b"a", b"b"))
print(b"".maketrans(b"a", b"q")[97], bytearray().maketrans(b"a", b"r")[97])
for args in [(b"a",), (1, b"a"), (b"a", "b"), (b"a", b"bc"), (), (b"a", b"b", b"c")]:
    print(tries(lambda: bytes.maketrans(*args)))
put = bytes.maketrans
print(put(b"a", b"z")[97], hasattr(bytes, "maketrans"))
print("abc".translate(str.maketrans("ab", "xy")))
