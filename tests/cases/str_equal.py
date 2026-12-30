# SPDX-License-Identifier: MIT
# str == and != in every form the runtime has: two strs, a literal, a union that may hold a str
# (str.hpp compares sizes, then the first and last characters, then the rest).


def same(s: str) -> str:
    return "".join([c for c in s])   # an object of its own


def pairs(a: str, b: str) -> None:
    print(a == b, a != b, b == a, len(a), len(b))


def maybe(x: str | None) -> list[bool]:
    return [x == "", x == "a", x == "ab", x == "a\0b", x != "abc", "abc" == x, "abd" != x, x == "日本"]


def three(x: str | int | None, y: str) -> list[bool]:
    return [x == y, x != y, y == x, y != x, x == "12", x != "12", x == 12]


def optionals(x: str | None, y: str | None) -> list[bool]:
    return [x == y, x != y]


def text(n: int) -> str:
    print("text", n)
    return "a" * n


def literal(s: str) -> list[bool]:
    return [s == "", s == "a", s == "ab", s == "abc", s == "a\0b", s == "a long literal, of more than thirty-two bytes",
            s != "a long literal, of more than thirty-two byteS", "é" == s]


words = ["", "a", "b", "ab", "aa", "ba", "abc", "axc", "abd", "xbc", "a\0b", "a\0c", "é", "è", "日本", "日木",
         "a long literal, of more than thirty-two bytes", "a long literal, of more than thirty-two byteS", "a long literal, of more thaN thirty-two bytes"]
for p in words:
    for q in words:
        assert (p == q) == (words.index(p) == words.index(q))
        assert (same(p) == same(q)) == (same(p) == q) == (not same(p) != q)
    pairs(p, same(p))
    print(literal(same(p)), maybe(same(p)), three(p, same(p)), optionals(p, same(p)))
pairs("abc", "axc")
pairs("ab", "abc")
print(maybe(None), three(12, "12"), three(None, "None"), optionals(None, ""), optionals(None, None))
d = {same(w): i for i, w in enumerate(words)}
print([d[same(w)] for w in words], same("nope") in d)
m: str | None = "aaa"
print(m == text(3), text(2) != m, text(1) == text(1))
