# binascii: hex, base64 (lenient and strict) and crc32, against CPython.
import binascii


def show(data: bytes) -> None:
    for strict in [False, True]:
        try:
            print(data, binascii.a2b_base64(data, strict_mode=strict))
        except binascii.Error as e:
            print(data, e)


samples = [b"", b"a", b"ab", b"abc", b"abcd", b"hello, world", bytes(range(256))]
for data in samples:
    coded = binascii.b2a_base64(data)
    print(coded, binascii.b2a_base64(data, newline=False), binascii.a2b_base64(coded) == data)
    print(binascii.hexlify(data), binascii.b2a_hex(data, ":"), binascii.hexlify(data, "-", 4),
          binascii.hexlify(data, "_", -3), binascii.hexlify(data, ".", 0))
    print(binascii.a2b_hex(binascii.hexlify(data)) == data, binascii.unhexlify(binascii.hexlify(data).upper()) == data)
    print(binascii.crc32(data), binascii.crc32(data, 12345), binascii.crc32(data, -1))
for text in [b"QQ==", b"QQ", b"Q", b"QUJD=", b"QQ=", b"=QQ==", b"QQ===", b"QQ==QQ==", b"QQ=Q", b"QU!JD",
             b"QUI==", b"QUJD QUJD", b"QUI=x", b"====", b"Q=", b"QUJDQ", b"QUJDQ=="]:
    show(text)
for bad in [b"a", b"zz", b"0g"]:
    try:
        print(binascii.unhexlify(bad))
    except binascii.Error as e:
        print(e)
    except ValueError:
        print("not an Error")

# the inputs of CPython's test_binascii (strict mode, padding, invalid lengths, hex): the same
# results and messages in both modes
for text in [b"ab===", b"ab====", b"ab==:", b"abc=a", b"abc=:", b"ab==\n", b"abc==", b"abc===", b"abc====",
             b"abc=====", b"\nab==", b"ab:(){:|:&};:==", b"a\nb==", b"a\x00b==", b"=", b"==", b"===", b"====",
             b"=====", b"ab=c=", b"ab=ab==", b"abcd=", b"abcd==", b"abcd===", b"abcd====", b"abcd=====",
             b"ab==c=", b"ab==cd", b"abc=d", b"ab", b"ab=", b"abc", b"abcdef", b"abcdef=", b"abcdefg",
             b"a=b=", b"a\nb=", b"a", b"a=", b"a==", b"a===", b"a" * 5, b"a" * (4 * 87 + 1), b"A\tB\nC ??DE"]:
    show(text)
packed = b"{s\x05\x00\x00\x00worldi\x02\x00\x00\x00s\x05\x00\x00\x00helloi\x01\x00\x00\x000"
hexed = binascii.b2a_hex(packed)
print(hexed, binascii.a2b_hex(hexed) == packed)
print(binascii.hexlify(packed, ".", 8), binascii.b2a_hex(packed, ":"))
for bad in [hexed[:-1], hexed[:-1] + b"q", b"\xff\xff", b"0G", b"0g", b"G0", b"g0"]:
    try:
        print(binascii.a2b_hex(bad))
    except binascii.Error as e:
        print(e)
crc = binascii.crc32(b"Test the CRC-32 of")
print(binascii.crc32(b" this string.", crc))
