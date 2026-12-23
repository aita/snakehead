# SPDX-License-Identifier: MIT
"""s[i] compared with a character and looked for in a literal, and indexing and slicing strs that are
not all ASCII, long ones (which keep an index) at the edges of its steps."""


def kind(s: str, i: int) -> str:
    c = s[i]
    if s[i] == "(" or "[" == s[i]:
        return "open"
    if c in ")]" or s[i] in "":
        return "close"
    if s[i] in " \t\n" or c == "\u3000":
        return "space"
    if s[i] == "é" or s[i] in "ñ漢😀":
        return "wide"
    if s[i] == "'" or s[i] == "\\" or s[i] == '"':
        return "quote"
    if s[i] != "x" and s[i] not in "yz":
        return "other"
    if s[i] == "xy" or s[i] == "":
        return "never"
    return "xyz"


def same(s: str) -> bool:
    chars = [c for c in s]
    n = len(chars)
    if n != len(s):
        return False
    for i in range(n):
        if s[i] != chars[i] or s[i - n] != chars[i] or not s[i] == chars[i]:
            return False
    i = 0
    while i < n:
        j = (i * 7 + 3) % n
        a, b = min(i, j), max(i, j)
        if s[a:b] != "".join(chars[a:b]) or s[j] != chars[j]:
            return False
        if s[a:b:3] != "".join(chars[a:b:3]) or s.find(chars[j], a) != index_from(
            chars, chars[j], a
        ):
            return False
        i += 5
    return True


def index_from(chars: list[str], c: str, start: int) -> int:
    for i in range(start, len(chars)):
        if chars[i] == c:
            return i
    return -1


def brackets(s: str) -> int:
    depth = 0
    deepest = 0
    i = 0
    while i < len(s):
        c = s[i]
        if c == "(":
            depth += 1
            deepest = max(deepest, depth)
        elif c == ")":
            depth -= 1
        i += 1
    return deepest


def grow(piece: str, n: int) -> tuple[int, int, int]:
    s = ""
    quotes = same = word = 0
    for i in range(n):
        s += piece
        if s[-1] == "é":
            quotes += 1
        if s[i // 2] != "a":
            same += 1
        if s[i] in "ab€":
            word += 1
        if "é" == s[len(s) - 1] and s[0] == s[1]:
            same += 100
    return quotes, same, word


def after(n: int) -> str:
    s = "é"
    for i in range(n):
        s += "x€"[i % 2]
    out = ""
    for i in range(0, len(s), 37):
        if s[i] == "€":
            out += "e"
        elif s[i] in "xyz":
            out += s[i]
        else:
            out += "?"
    try:
        print(s[n + 5] == "a")
    except IndexError as e:
        print(e)
    return out


def main() -> None:
    text = "([ )]\t\n\u3000éñ漢😀'\\\"xyzw\x00"
    print([kind(text, i) for i in range(len(text))])
    print(kind(text, -1), kind(text, -2), text[-1] == "\x00", text[18] in "w\x00")
    for unit in [
        "é",
        "aé",
        "漢",
        "abc漢",
        "😀",
        "x😀yz",
        "aaaaaaaaaaaaaaaé",
        "\ud800b",
    ]:
        for n in [1, 62, 63, 64, 65, 126, 127, 128, 129, 130, 191, 192, 193, 256, 700]:
            s = (unit * n)[:n]
            if not same(s) or not same("a" * (n % 70) + s + "z"):
                print("differs", len(unit), n)
    print(
        brackets("(é(" * 500 + ")" * 1000),
        ("é" * 200)[199] == "é",
        ("a" * 127 + "é")[127] == "é",
    )
    for bad in [200, -201]:
        try:
            print(("é" * 200)[bad] == "é")
        except IndexError as e:
            print("IndexError", e)
    # strs that grow in place (s += piece), read while they grow and after
    print(grow("a", 300), grow("aé", 300), grow("€b", 300))
    print(after(400), after(10))


if __name__ == "__main__":
    main()
