# SPDX-License-Identifier: MIT
# struct with formats that are bytes, and what a Struct shows
import struct

H = struct.Struct(b"<4sI")
F = b">h"


def main() -> None:
    data = H.pack(b"abcd", 7)
    a, b = H.unpack(data)
    print(a, b + 1, H, repr(H), H.format, struct.calcsize(b"<iq"), struct.calcsize("<h"))
    print(struct.unpack(F, b"\x01\x02")[0] + 1, struct.pack(b"<h", 3), [struct.Struct("=i2H")])
    f = "<i" + "\0"
    try:
        print(struct.calcsize(f))
    except struct.error as e:
        print(e)


main()
