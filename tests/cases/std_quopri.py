# quopri and binascii's quoted-printable, against CPython.
import binascii
import quopri

SAMPLES: list[bytes] = [
    b"", b"hello", b"a=b", b"trailing space \nand tab\t\n", b".\n..a\n", b"x" * 200, b"word " * 40, b"\x00\xff\x80~\x7f",
    b"crlf\r\nlines \r\n", b"_under_score", b"mixed\rcr\nlf", "héllo wörld".encode(),
]
for data in SAMPLES:
    coded = quopri.encodestring(data)
    print(coded, quopri.decodestring(coded) == data)
    print(quopri.encodestring(data, True), quopri.encodestring(data, header=True))
    print(binascii.b2a_qp(data, istext=False))
for text in [b"=", b"=\n", b"=3", b"=41=62", b"a=\r\nb", b"==41", b"=zz", b"a_b", b"=\rxyz\nrest"]:
    print(quopri.decodestring(text), quopri.decodestring(text, header=True), binascii.a2b_qp(text))
