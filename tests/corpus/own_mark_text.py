# SPDX-License-Identifier: MIT
# The text that marks a program's own member beside a private name of our standard library (Syntax.Own_member) is a text like any
# other where the program itself has it: in a str, beside such a member too
import random


class Own(random.Random):
    """_index is a name of random.Random's in our standard library, and of the program's own here"""

    def __init__(self) -> None:
        super().__init__(1)
        self._index = 3


MARK = "$own\ue000"
d = {"n": 1, "n$own\ue000": 2}
print(len(MARK), len(b"$own\xee\x80\x80"), [ord(c) for c in MARK], len(f"{len(d)}$own\ue000"))
print("xa$own\ue000b".replace("a$own\ue000b", "-"), len(d), [len(k) for k in d])
print(Own()._index, getattr(Own(), "_index"), MARK == "$own" + chr(0xE000))
