# SPDX-License-Identifier: MIT
"""A list or a tuple spread into the *args of a function without hints: its items are what the parameter takes."""


def total(first, *xs):
    t = first
    for x in xs:
        t += x
    return t


def passed_on(*xs):
    return total(1, *xs)


class Names:
    def join(self, *names):
        return ",".join(names)

    def closed(self, *names):
        return self.join(*names, "z")


print(passed_on(1, 2, 3))
ys = [4, 5]
print(total(3, *ys), total(1, *(2, 3)), total(0, 6, *ys), Names().closed("a", "b"))
