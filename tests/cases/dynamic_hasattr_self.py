# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""hasattr(self, "f") of a field that an object may not have yet, and of what else may answer for it."""


class Lazy(object):
    def __init__(self, go):
        if go:
            self.value = 1

    def has(self):
        return hasattr(self, "value")

    def fill(self):
        if not hasattr(self, "value"):
            self.value = 0
        self.value += 1
        return self.value


class Below(Lazy):
    value = 9


class Late(Lazy):
    def __init__(self):
        pass

    @property
    def other(self):
        return hasattr(self, "value")


class Answers(object):
    def __init__(self, go):
        if go:
            self.value = 1

    def __getattr__(self, name):
        if name == "value":
            return 7
        raise AttributeError(name)

    def has(self):
        return hasattr(self, "value"), hasattr(self, "nothing")


class Shared(object):
    size = 3

    def __init__(self, go):
        if go:
            self.size = 4

    def has(self):
        return hasattr(self, "size"), self.size


a, b = Lazy(True), Lazy(False)
print(a.has(), b.has(), a.fill(), b.fill(), b.fill(), b.has())
print(Below(False).has(), Below(False).fill(), Late().has(), Late().other, Late().fill())
print(Answers(True).has(), Answers(False).has(), Shared(True).has(), Shared(False).has())
c = Lazy(False)
setattr(c, "val" + "ue", 5)
print(c.has(), c.fill())
