# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A class's value that a function named float gives is no number of the compiler's."""


def float(x):
    return "mine"


class Late(object):
    size = 4
    named = float(size)

    def read(self):
        return self.named, self.size


print(Late().read())
