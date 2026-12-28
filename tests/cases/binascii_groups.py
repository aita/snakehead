# SPDX-License-Identifier: MIT
"""Base64 and hexadecimal text: every length and byte, and text that is wrong at each place of a group."""
import base64
import binascii


def decoded(text: bytes, strict: bool) -> str:
    try:
        return repr(binascii.a2b_base64(text, strict_mode=strict))
    except binascii.Error as e:
        return str(e)


def unhexed(text: bytes) -> str:
    try:
        return repr(binascii.unhexlify(text))
    except binascii.Error as e:
        return str(e)


def base16(text: bytes, casefold: bool) -> str:
    try:
        return repr(base64.b16decode(text, casefold))
    except binascii.Error as e:
        return str(e)


def main() -> None:
    every = bytes([i for i in range(256)])
    for n in range(20):
        data = every[250 - n:250]
        text = binascii.b2a_base64(data)
        print(n, text, binascii.b2a_base64(data, newline=False), binascii.hexlify(data), base64.b16encode(data))
        print(decoded(text, False), decoded(text[:-1], True), unhexed(binascii.hexlify(data)), base64.urlsafe_b64encode(data))
    text = base64.b64encode(every)
    print(base64.b64decode(text) == every, binascii.unhexlify(binascii.hexlify(every)) == every, len(text))
    print(base64.b64decode(base64.encodebytes(every)) == every, base64.urlsafe_b64decode(base64.urlsafe_b64encode(every)) == every)
    print(base64.b64encode(every[200:], b"-_"), base64.b64decode(base64.b64encode(every, b"!?"), b"!?") == every)
    # one other character, at each place of the first groups and of the last
    good = b"AbCd+/09wxyz"
    for other in [b"=", b"\n", b"-", b"\x80", b"\xff", b"\0", b" "]:
        for at in range(len(good) + 1):
            for wrong in [good[:at] + other + good[at:], good[:at] + other + good[at + 1:]]:
                print(other, at, len(wrong), decoded(wrong, False), "|", decoded(wrong, True))
    for end in [b"=", b"==", b"===", b"A", b"A=", b"A==", b"A===", b"AB", b"AB=", b"AB==", b"AB===", b"ABC", b"ABC=", b"ABC==", b"AB==AB==", b"AB=C="]:
        print(end, decoded(end, False), "|", decoded(end, True), "|", decoded(good + end, False), "|", decoded(good + end, True))
    for c in [0, 47, 48, 57, 58, 64, 65, 70, 71, 96, 97, 102, 103, 128, 255]:
        one = bytes([c])
        print(c, unhexed(b"0" + one), unhexed(one + b"0"), unhexed(b"00ff" + one + b"1"), unhexed(one), base16(b"00" + one + b"A", False),
              base16(b"00" + one + b"A", True), base16(one, True))


main()
