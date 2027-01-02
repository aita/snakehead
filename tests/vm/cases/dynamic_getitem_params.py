# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Objects walked by a __getitem__ that takes more than one index


class Rest:
    def __getitem__(self, *i):
        if i[0] > 3:
            raise IndexError(i[0])
        return i


class Default:
    def __getitem__(self, i, step=10):
        if i > 2:
            raise IndexError
        return i * step


class Named:
    def __getitem__(self, i, *, scale=2):
        if i > 2:
            raise IndexError
        return i * scale


class Wrong:
    def __getitem__(self, i, more):
        return i


def main():
    for o in [Rest(), Default(), Named()]:
        print(o[1], list(o), [x for x in o], 20 in o, 4 in o, (2,) in o, sum([1 for x in o]))
        for x in o:
            print(x, end=" ")
        print()
    for o in [Wrong(), [1]]:
        try:
            print(1 in o)
        except TypeError as e:
            print(e)


main()
