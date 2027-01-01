# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""str.translate(): a table asked once for each ASCII character, a mapping of the program's at each one."""


class Counting:
    def __init__(self):
        self.asked = []

    def __getitem__(self, code):
        self.asked.append(code)
        if code == 98:
            raise LookupError
        return len(self.asked) + 64 if code < 128 else "?"


text = "abcabcabc é€a\0b"
print(text.translate({97: "X", 98: None, 99: "long", 233: "e", 0: "0"}))
print(text.translate({97: 233, 98: "é", 32: 0x1F600}), text.translate({}), "".translate({97: 1}))
print(repr(text.translate(str.maketrans("ab", "ba", "c"))))
print("aaa".translate({97: ""}) == "", "abab".translate({97: 98, 98: 97}))
for bad in ({97: 0x110000}, {97: -1}, {97: 1.5}):
    try:
        print(text.translate(bad))
    except (ValueError, TypeError) as e:
        print(type(e).__name__, e)
c = Counting()
print("aacaé".translate(c), c.asked)
