# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A class and a local by the names that the inference would give its type parameters."""


class T:
    def __repr__(self):
        return "T()"


def pick(a, b):
    U = T()
    print(U)
    return a if a else b


print(pick(1, 2), pick("", "x"), pick(T(), T()))
