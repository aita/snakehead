# SPDX-License-Identifier: MIT
"""What a class of a loaded module that derives from the program's cannot have, or do: each a TypeError (or CPython's own error)."""
import decimal

import derive_api as api
import derive_data_api as data
from derive_more import Outer


def static():
    class C(api.Shape):
        @staticmethod
        def unit():
            return "mm"


def field():
    class C(api.Shape):
        def name(self):
            return "x"


def default():
    class C(api.Shape):
        def label(self, prefix="the", *, end="."):
            return prefix


def data_repr():
    class C(data.Labelled):
        def __repr__(self):
            return "x"


def kind():
    class C(api.Shape):
        def twice(self):
            return 2.0


def closed():
    class C(api.Closed):
        pass


def value():
    class C(api.Point):
        pass


def function():
    class C(api.show):
        pass


def library():
    class C(decimal.Decimal):
        pass


def loaded():
    class C(Outer):
        pass


class Late(api.Shape):
    def __init__(self, what):
        self.what = what
        if what == "none":
            return
        if what == "read":
            super().area()
        if what == "give":
            api.show(self)
        try:
            super().__init__(5)
        except TypeError as e:
            print("init:", e)


def none():
    Late("none")


def read():
    Late("read")


def give():
    Late("give")


def failed():
    Late("failed")


class Wrong(api.Shape):
    kind = 5

    def area(self):
        return "large"


def result():
    api.show(Wrong("w"))


def attribute():
    api.kind_of(Wrong("w"))


def main():
    for f in (static, field, default, data_repr, kind, closed, value, function, library, loaded, none, read, give, failed, result, attribute):
        try:
            f()
        except TypeError as e:
            print(f"{f.__name__}: {e}")
        else:
            print(f"{f.__name__}: nothing")
