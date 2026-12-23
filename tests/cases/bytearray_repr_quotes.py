# SPDX-License-Identifier: MIT
# repr() of a bytearray escapes a ' between double quotes too, as CPython's; a bytes does not.
for b in [b"a'b", b"a\"b", b"a'\"b", b"'\\\n\xff", b""]:
    print(b, bytearray(b), repr(bytearray(b)), [bytearray(b)])
