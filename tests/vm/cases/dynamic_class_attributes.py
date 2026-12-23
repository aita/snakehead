# SPDX-License-Identifier: MIT
# Class attributes of typed classes read by dynamic code: an object's own where it has one, else its
# class's.
import dynamic_attribute_reader as reader


class I:
    v = 3
    n = 5
    xs = [1, 2]
    name = "nm"
    f = 1.5
    opt: str | None = None

    def set(self) -> None:
        self.v = 4
        self.name = "own"


class J(I):
    v = 9
    xs = [7]
    n = 6


i = I()
reader.info(i)
i.set()
reader.info(i)
reader.info(J())
j = J()
reader.put(j, 11)
print(j.v, J.v, J().v)
