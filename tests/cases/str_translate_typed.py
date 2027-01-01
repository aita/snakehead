# SPDX-License-Identifier: MIT
"""str.translate() of typed code: a table asked once for each ASCII character."""


text = "abcabcabc é€a\0b"
print(text.translate({97: "X", 98: "", 99: "long", 233: "e", 0: "0"}))
print(repr(text.translate(str.maketrans("ab", "ba", "c"))))
print("aaa".translate({97: ""}) == "", "abab".translate({97: 98, 98: 97}))
