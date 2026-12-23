"""repr() of a bytearray escapes a single quote even between double quotes, which bytes' does not."""

for b in [b"'", b'"', b"'\"", b"it's", b"\\'\n\xff", b""]:
    print(bytearray(b), b, repr(bytearray(b)), f"{bytearray(b)}", [bytearray(b)])
