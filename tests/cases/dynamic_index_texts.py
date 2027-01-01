# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A text that asks an object for a key by its `__getitem__` (`"%(key)s" % o`, `"{0[key]}".format(o)`): a str comes where the
# program's own indexes give ints alone.
import string


class Key:
    def __getitem__(self, i):
        return i


class Counted:
    def __init__(self):
        self.asked = 0

    def __getitem__(self, i):
        self.asked += 1
        return [i, self.asked]


class Named(Key):
    def keys(self):
        return ["a"]


class Later:
    def __getitem__(self, i):
        return i


class Shown:
    def __getitem__(self, i):
        return i + 1

    def __repr__(self):
        return "Shown"


def put(text, o):
    return text % o


k = Key()
print(k[1] + 1, "%(a)s and %(b)r" % k)
c = Counted()
text = "<%(k)s>"
text %= c
print(c[1], text, c.asked)
n = Named()
print(n[2] + 1, string.Template("$a").substitute(n))
late = Later()
print(late[3] + 1, put("%(key)s", late), put("%d", 3), put("%s", [1]))
s = Shown()
print(s[4] + 1, "%s" % s, "%r!" % (s,))
made = "{0[a]}".format
print(k[5] + 1, made({"a": "of a dict"}))
print(k[6] + 1, made(k))
