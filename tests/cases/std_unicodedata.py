# SPDX-License-Identifier: MIT
"""unicodedata: the properties, the names and the normal forms of some characters of each kind."""

import unicodedata


def shown(c: str) -> str:
    return (f"{ord(c):04X} {unicodedata.category(c)} {unicodedata.bidirectional(c)!r} {unicodedata.combining(c)} {unicodedata.mirrored(c)}"
            f" {unicodedata.east_asian_width(c)} {unicodedata.decomposition(c)!r} {unicodedata.name(c, '-')}"
            f" {unicodedata.decimal(c, None)} {unicodedata.digit(c, None)} {unicodedata.numeric(c, None)}")


for ch in "a\0 (٣²½Ⅷ億éǅﬁ가각一\u0301\u05b0\u200b\ud800\ue000\uffff😀\U0001fffe\U000323b0\U0003ffff\U000e0041\U000f0000\U0010ffff":
    print(shown(ch))

for c in range(0x80, 0x323B0, 1499):
    print(shown(chr(c)))

text = "Ǆ a\u0323\u0307 a\u0307\u0323 ﬁ ① 각 가\u11a8 Å \u212b \u0344 ｶﾞ \u1e9b\u0323"
for form in ("NFC", "NFD", "NFKC", "NFKD"):
    made = unicodedata.normalize(form, text)
    print(form, [f"{ord(c):X}" for c in made], unicodedata.is_normalized(form, text), unicodedata.is_normalized(form, made), unicodedata.normalize(form, "ascii"))

for name in ("SNOWMAN", "latin small letter e with acute", "HANGUL SYLLABLE GAG", "CJK UNIFIED IDEOGRAPH-4E00", "NULL", "KEYCAP DIGIT ONE", "LATIN",
             "", "HANGUL SYLLABLE X", "a" * 300):
    try:
        print([ord(c) for c in unicodedata.lookup(name)])
    except KeyError as e:
        print("KeyError", e)

for what in ("decimal", "digit", "numeric", "name"):
    try:
        if what == "decimal":
            print(unicodedata.decimal("\0"))
        elif what == "digit":
            print(unicodedata.digit("\0"))
        elif what == "numeric":
            print(unicodedata.numeric("\0"))
        else:
            print(unicodedata.name("\0"))
    except ValueError as e:
        print("ValueError", e)
try:
    unicodedata.category("ab")
except TypeError as e:
    print("TypeError", e)
try:
    unicodedata.normalize("NF", "é")  # type: ignore[arg-type]
except ValueError as e:
    print("ValueError", e)
print(unicodedata.unidata_version, "".join(c for c in unicodedata.normalize("NFD", "Crème Brûlée") if not unicodedata.combining(c)))
