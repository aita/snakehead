# SPDX-License-Identifier: MIT
# repr() of a bytearray escapes a ' between double quotes too, as CPython's; a bytes does not.
for b in [b"'", b'"', b"'\"", b"it's", b"a'b", b"a\"b", b"a'\"b", b"'\\\n\xff", b""]:
    print(b, bytearray(b), repr(bytearray(b)), f"{bytearray(b)}", [bytearray(b)])
