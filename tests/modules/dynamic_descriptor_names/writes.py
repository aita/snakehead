# SPDX-License-Identifier: MIT
# snakehead: dynamic
class Field:
    def __get__(self, o, c=None):
        return "writes"

    def __set__(self, o, v):
        print("set", v)


class Shared(Field):
    def __set__(self, o, v):
        print("shared", v)


class B:
    x = Field()
