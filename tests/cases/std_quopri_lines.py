# SPDX-License-Identifier: MIT
"""binascii.b2a_qp() and a2b_qp(): bytes of every kind, about the length of a line and its end, with each option, and streams
that are no quoted-printable; unhexlify() of a digit that is none at every place."""

import binascii
import random

r = random.Random(3)
PIECES = [
    b"a",
    b"xyz",
    b" ",
    b"\t",
    b"=",
    b".",
    b"_",
    b"\n",
    b"\r\n",
    b"\r",
    b"\xe9",
    b"\x00",
    b"=3D",
    b"=\n",
    b"=\r\n",
    b"==",
    b"=a",
    b"=4",
    b"~\x7f",
    b"x" * 70,
]


def crc(parts: list[bytes]) -> str:
    return f"{binascii.crc32(b'|'.join(parts)):08x}"


for quotetabs in (False, True):
    for istext in (False, True):
        for header in (False, True):
            out: list[bytes] = []
            for _ in range(3000):
                data = b"".join(
                    [PIECES[r.randrange(len(PIECES))] for _ in range(r.randrange(12))]
                )
                text = binascii.b2a_qp(data, quotetabs, istext, header)
                out.append(text)
                out.append(binascii.a2b_qp(text, header))
                out.append(binascii.a2b_qp(data, header))
            print(quotetabs, istext, header, crc(out))
for n in range(70, 80):
    print(n, binascii.b2a_qp(b"a" * n + b" \n"), binascii.b2a_qp(b"b" * n + b"="))
good = bytes(range(256)).hex().encode()
print(
    binascii.unhexlify(good) == bytes(range(256)),
    binascii.unhexlify(good.upper()) == bytes(range(256)),
)
bad = 0
for at in range(0, len(good), 7):
    for c in b"/:@G`g\x00\xff ":
        try:
            binascii.unhexlify(good[:at] + bytes([c]) + good[at + 1 :])
        except binascii.Error:
            bad += 1
print(bad)
