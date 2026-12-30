# base64's arguments, and Ascii85, Base85 and Z85, against CPython.
import base64
import binascii
import random



def ascii85() -> None:
    random.seed(5)
    samples = [b"", b"a", b"ab", b"abc", b"abcd", b"\0" * 4, b"\0" * 5, b"\0" * 3, b"    ", b"      ", b"\xff" * 9,
               b"www.python.org", bytes(range(255)), b"\0\0\0\0    \0\0\0\0x", random.randbytes(100)]
    for data in samples:
        for spaces in [False, True]:
            for pad in [False, True]:
                for adobe in [False, True]:
                    for wrap in [0, 1, 7]:
                        text = base64.a85encode(data, foldspaces=spaces, wrapcol=wrap, pad=pad, adobe=adobe)
                        back = base64.a85decode(text, foldspaces=spaces, adobe=adobe)
                        if back[: len(data)] != data or len(back) - len(data) != (-len(data) % 4 if pad else 0):
                            print("wrong", data, text, back)
                print(base64.a85encode(data, foldspaces=spaces, pad=pad))
        print(base64.a85encode(data, wrapcol=20, adobe=True))
        print(base64.b85encode(data), base64.z85encode(data), base64.b85encode(bytearray(data), True))
        print(base64.b85decode(base64.b85encode(data)) == data, base64.z85decode(base64.z85encode(data).decode()) == data)
    print(base64.a85decode("<~GB\\6`E-ZP=Df.1GEb>~>", adobe=True), base64.a85decode(b"GB\\6`E- ZP=Df.\n1GEb>"))
    print(base64.a85decode(b"GB\\6`.E.-ZP=Df.1GEb>", ignorechars=b"."), base64.a85decode(b"y+<U", foldspaces=True))


def errors() -> None:
    for text in ["malformed", "<~malformed", "malformed~>", "\u00fc", "zz!z", "!!z", "!!y", "s8W-!", "s8W-\"", "x", "ab\x7f", "s8W*"]:
        for adobe in [False, True]:
            try:
                print(text.encode(), adobe, base64.a85decode(text, adobe=adobe))
            except ValueError as e:
                print(text.encode(), adobe, str(e).encode())
    for text in ["|NsC0", "|NsC1", "|NsC", "a b", "\"", "~", "~~", "%nSc0", "%nSc1", "%nSc", "\u00e9", "ab;c"]:
        try:
            print(text.encode(), base64.b85decode(text))
        except ValueError as e:
            print(text.encode(), e)
        try:
            print(text.encode(), base64.z85decode(bytearray(text, "latin-1")))
        except ValueError as e:
            print(text.encode(), e)


def arguments() -> None:
    data = bytearray(b"\xfb\xef\xbe\xff snakehead")
    print(base64.b64encode(data), base64.b64encode(data, None), base64.b64encode(data, bytearray(b"*$")), base64.urlsafe_b64encode(data))
    print(base64.b64decode("*$*$", "*$"), base64.b64decode("****", b"**"), base64.standard_b64decode("++//"))
    print(base64.urlsafe_b64decode("--__"), base64.b64decode(bytearray(b"++//"), None, True))
    print(base64.b32encode(data), base64.b32decode(base64.b32encode(data).decode()) == data, base64.b32decode("M1023456", map01="L"))
    print(base64.b32hexdecode("64p36d1l", True), base64.b16encode(data), base64.b16decode("0Fab", True))
    print(base64.encodebytes(data), base64.decodebytes(bytearray(b"QUJD\n")))
    for bad in [b"", b"a", b"abc"]:
        try:
            print(base64.b64encode(b"x", bad))
        except AssertionError as e:
            print("AssertionError", e)
        try:
            print(base64.b64decode(b"eA==", bad))
        except AssertionError as e:
            print("AssertionError", e)
    try:
        print(base64.b64decode("\u00fc"))
    except ValueError as e:
        print(e)
    try:
        print(base64.b16decode("xy"))
    except binascii.Error as e:
        print(e)


ascii85()
errors()
arguments()
