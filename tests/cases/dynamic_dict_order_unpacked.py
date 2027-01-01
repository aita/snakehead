# SPDX-License-Identifier: MIT
# snakehead: mode=python
# The order of the attributes in __dict__ where one statement sets more than one.
class R:
    def __init__(self, w, h=None):
        self.w, self.h = w, h or w
        if w:
            self.z = self.k = 1
        else:
            self.z, self.k = 2, 3

    def __repr__(self):
        return ", ".join(f"{k}={v}" for k, v in self.__dict__.items())


class S(R):
    def __init__(self, *a):
        self.y, (self.b, self.a), *self.rest = a
        super().__init__(1)


print(R(1, 2), "|", R(0), "|", S(1, (2, 3), 4, 5))
print(list(vars(S(1, "ab"))))
for k in vars(R(5)):
    print(k)
