# SPDX-License-Identifier: MIT
"""Bases that a class of a loaded module cannot have beside each other."""
import derive_level_api as api
from derive_base import Mixin, Outer


def two():
    class C(api.Shape, api.Unit):
        pass


def before():
    class C(api.Shape, Mixin):
        pass


def order():
    class A(Outer):
        pass

    class C(Outer, A):
        pass


def kind():
    class Named:
        def make(self):
            return 1

    class C(Named, api.Knob):
        pass


def main():
    for f in (two, before, order, kind):
        try:
            f()
        except TypeError as e:
            print(f"{f.__name__}: {e}")
        else:
            print(f"{f.__name__}: nothing")
