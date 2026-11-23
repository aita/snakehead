"""str's case and class methods on text outside ASCII, against CPython: full case mappings
and special casings ('ß'.upper() == 'SS', 'İ'.lower(), ligatures, Greek with iota
subscripts), the final sigma in lower(), capitalize(), title() and swapcase(), title-case
digraphs (ǅ), casefold(), and the predicates over Latin-1, Greek, Cyrillic, Armenian,
Georgian, Cherokee, CJK, combining marks, digits of other scripts and numerals. Then every
method over whole blocks of code points, summed up per block (blocks unchanged since
Unicode 15, so that an older CPython agrees too), and repr() of characters it escapes."""

from typing import Final

MODULUS: Final = 1000000007


def mix(h: int, s: str) -> int:
    for ch in s:
        h = (h * 131 + ord(ch)) % MODULUS
    return (h * 131 + 1) % MODULUS


def flags(s: str) -> int:
    bits = [s.isalpha(), s.isdigit(), s.isdecimal(), s.isnumeric(), s.isalnum(), s.isupper(),
            s.islower(), s.istitle(), s.isspace(), s.isprintable(), s.isidentifier(), s.isascii()]
    n = 0
    for b in bits:
        n = n * 2 + (1 if b else 0)
    return n


def block(start: int, stop: int) -> int:
    h = 0
    for c in range(start, stop):
        ch = chr(c)
        for s in [ch, "A" + ch, ch + "Σ", "AΣ" + ch, "a" + ch + "b"]:
            h = mix(h, s.upper())
            h = mix(h, s.lower())
            h = mix(h, s.title())
            h = mix(h, s.capitalize())
            h = mix(h, s.swapcase())
            h = mix(h, s.casefold())
            h = (h * 8191 + flags(s)) % MODULUS
    return h


def main() -> None:
    words = [
        "straße", "ﬃ ﬂ ﬅ", "ŉ ǰ ΐ ΰ", "İstanbul", "ı i İ I", "ǅemal ǈ ǋ ǲ", "ǆ Ǆ ǉ Ǉ",
        "ὈΔΥΣΣΕΎΣ", "ᾳ ᾼ ῳ ῼ ᾀ ᾈ ᾷ", "ΟΔΟΣ ΟΔΟΣ.", "Σ", "ΑΣ", "ΑΣΑ", "Α.Σ", "ΑΣ'Β", "ΑΣ\u00ad",
        "ΑΣ\u0301", "Α\u0301Σ", "1Σ", "ΣΑ", "ΣΣ", "ABΣ Σ ΣB",
        "Привет, мир", "ЁЖИК в тумане", "ǄǅǆΣσς", "Ⓐⓑ Ⅻⅻ", "ᏣᎳᎩ ꮳꮃꭹ",
        "Բարև Ձեզ", "ﬓ ﬔ", "Ⴀ ⴀ Ა ა", "ʰʲ ˢ", "ɐ ɑ ɒ Ɐ Ɑ Ɒ", "ȿ ɀ Ȿ Ɀ",
        "日本語のテキスト", "汉字 漢字", "한국어 텍스트", "ＡＢＣ ａｂｃ １２３",
        "e\u0301 a\u0308 o\u0302", "\u0345", "Ω ω Ω K Å", "ꙁ Ꙁ ꚙ", "𐐀𐐨 𐒰𐓘",
        "à la carte", "they're bill's friends", "hello wORLD ĳssel", "ǉubljana", "",
    ]
    digits = ["٠١٢", "०१२", "²³", "½¼", "Ⅻ", "①②", "๑๒", "𝟘𝟙", "一二三", "42", "4²", "x²"]
    # code point blocks whose properties are the same in Unicode 15 (CPython 3.12) and 16: left
    # out are U+019B and U+0264 (uppercase partners in 16), U+30FB and U+FF65 (XID_Continue)
    # and U+4E24 and U+4EAC (numeric)
    starts = [0x80, 0x180, 0x19C, 0x250, 0x265, 0x300, 0x370, 0x400, 0x530, 0x10A0, 0x13A0,
              0x1E00, 0x1F00, 0x2070, 0x2100, 0x2460, 0x2C00, 0x2C60, 0x2D00, 0x3000, 0x30FC,
              0x4E00, 0x4E25, 0x4EAD, 0xA640, 0xA720, 0xAB70, 0xAC00, 0xFB00, 0xFF00, 0xFF66,
              0x10400, 0x104B0, 0x1D400, 0x1E900]
    stops = [0x180, 0x19B, 0x250, 0x264, 0x300, 0x370, 0x400, 0x530, 0x590, 0x1100, 0x1400,
             0x1F00, 0x2000, 0x20A0, 0x2190, 0x2500, 0x2C60, 0x2C80, 0x2D30, 0x30FB, 0x3100,
             0x4E24, 0x4EAC, 0x4F00, 0xA6A0, 0xA7C0, 0xABC0, 0xAD00, 0xFB50, 0xFF65, 0xFFF0,
             0x10450, 0x10500, 0x1D800, 0x1E960]
    for w in words:
        print(repr(w), w.upper(), w.lower(), w.title(), w.capitalize(), w.swapcase(), w.casefold())
        print("   ", flags(w), len(w.upper()), len(w.lower()), w.upper().lower() == w.lower())
    for d in digits:
        print(d, d.isdigit(), d.isdecimal(), d.isnumeric(), d.isalnum(), d.isalpha(), flags(d))
    print("ß".upper() == "SS", "ΟΔΟΣ".lower(), "ǅ".swapcase(), "ǆ".title(), "ﬁx".capitalize())
    print("Straße".casefold() == "STRASSE".casefold(), "ﬃ".casefold(), "ẞ".lower(), "ẞ".casefold())
    print("_x1".isidentifier(), "1x".isidentifier(), "ℕ".isidentifier(), "x·y".isidentifier(),
          "ǅ".istitle(), "Ǆǆ".istitle(), "Σς".istitle(), "".isprintable(), "\u00ad".isprintable())
    print(repr("\u00a0\u00ad\u2028\u200b\ue000\U000f0000\u0378\ufdd0 é ✓ 字"))
    for k in range(len(starts)):
        print(starts[k], block(starts[k], stops[k]))


if __name__ == "__main__":
    main()
