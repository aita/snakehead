# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A class attribute that a method nothing calls reads: a read that never runs is of no type, and what it is passed to takes it."""
import os


class Base:
    base = os.path.join("a", "b")
    times = 3


class Below(Base):
    def make(self):
        os.mkdir(self.base)
        os.mkdir(os.path.join(self.base, "c"))
        return Below.base.upper() + self.base


class User:
    base = Below.base

    def shown(self):
        return os.path.basename(self.base), Below.times * 2


print(User().shown(), Below().base == User.base)
