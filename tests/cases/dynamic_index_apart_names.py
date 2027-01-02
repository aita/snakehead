# SPDX-License-Identifier: MIT
# snakehead: mode=python
# What may not be put apart for a name: a `tuple` of the module's own, and fields that a class pattern, a text or an error
# names, which stay one field (Semantic.Apart).
tuple = int


class Own(object):
    def __getitem__(self, i):
        if isinstance(i, tuple):
            return "an int"
        return "no int"


own = Own()
print(own[1], own[1, 2])


class A(object):
    def __init__(self, k):
        self.v = [k]
        self.text = [k]
        if k < 5:
            self.late = [k]


class B(A):
    def __init__(self, k):
        self.v = "b"
        self.text = "t"
        if k < 5:
            self.late = "l"


def which(o):
    match o:
        case B(v=x):
            return x
    return "no B"


print(A(1).v[0] + 1, B(1).v + "c", which(B(1)), which(A(1)))
print(A(1).text[0] + 1, B(1).text + "c", "{0.text}".format(B(1)))
print(A(1).late[0] + 1, B(1).late + "c")
try:
    print(B(7).late)
except AttributeError as e:
    print(e)
