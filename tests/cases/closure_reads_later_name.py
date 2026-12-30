# SPDX-License-Identifier: MIT
# A function within reads the variable that the function around it assigns below, not the module's of that name
n = 7


def f() -> int:
    def g() -> int:
        return n
    n = 5
    return g()


print(f())
