# SPDX-License-Identifier: MIT
"""__getitem__ called by a text that names a key: `%` and `%=`, str.format, format_map, string.Template."""
import string


class One:
    def __getitem__(self, at):
        return at


class Two:
    def __getitem__(self, at):
        return at


class Three:
    def __getitem__(self, at):
        return at


class Four:
    def __getitem__(self, at):
        return at


class Five:
    def __getitem__(self, at):
        return at


class Six:
    def __getitem__(self, at):
        return at


class Holder:
    def __init__(self):
        self.inner = Three()


class Seven(One):
    def keys(self):
        return ["a"]


class Eight:
    def __getitem__(self, at):
        return at


class Alone:
    def __getitem__(self, at):
        return at


def shown(text, o):
    return text.format(o)


print(One()[1], "%(a)s" % One())
text = "%(b)s"
text %= Two()
print(Two()[1], text)
h = Holder()
print(h.inner[1], "{0.inner[c]} {0.inner[4]}".format(h))
print(Four()[1], shown("{0[d]}", Four()))
print(Five()[1], "{x[e]}".format_map({"x": Five()}))
print(Six()[1], list(map("%(f)s".__mod__, [Six()])), b"%(a)b" % {b"a": b"x"})
print(Seven()[1], string.Template("$a").substitute(Seven()))
print(Eight()[1], str.format("{0[g]}", Eight()))
print(Alone()[1] + 1)
