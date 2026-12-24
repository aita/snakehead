# base64, against CPython.
import base64
import binascii

samples = [b"", b"f", b"fo", b"foo", b"foob", b"fooba", b"foobar", bytes(range(256)), b"\xff" * 7, b"\0" * 9]
for data in samples:
    print(base64.b64encode(data), base64.standard_b64encode(data), base64.urlsafe_b64encode(data),
          base64.b64encode(data, b"*&"))
    print(base64.b64decode(base64.b64encode(data)) == data, base64.urlsafe_b64decode(base64.urlsafe_b64encode(data)) == data,
          base64.b64decode(base64.b64encode(data, b"*&"), b"*&", True) == data)
    print(base64.b32encode(data), base64.b32hexencode(data), base64.b16encode(data))
    print(base64.b32decode(base64.b32encode(data)) == data, base64.b32hexdecode(base64.b32hexencode(data).lower(), True) == data,
          base64.b16decode(base64.b16encode(data)) == data)
    print(base64.b85encode(data), base64.b85encode(data, True), base64.b85decode(base64.b85encode(data)) == data)
    print(base64.encodebytes(data), base64.decodebytes(base64.encodebytes(data)) == data)
for text in [b"MZXW6===", b"mzxw6===", b"MZXW6==", b"MZXW6YQ", b"1ZXW6===", b"========", b"M1======", b"MY======"]:
    for fold, mapped in [(False, b"I"), (True, b"L")]:
        try:
            print(text, base64.b32decode(text, fold, mapped))
        except binascii.Error as e:
            print(text, e)
for text in [b"0A", b"0a", b"0", b"0G"]:
    try:
        print(base64.b16decode(text), base64.b16decode(text, True))
    except binascii.Error as e:
        print(e)
for text in [b"~~~~~", b"ab,de", b"a", b"abcdefg"]:
    try:
        print(base64.b85decode(text))
    except ValueError as e:
        print(e)
