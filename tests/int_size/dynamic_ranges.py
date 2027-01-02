# snakehead: mode=python
# SPDX-License-Identifier: MIT
# int-size: 64 32
"""Range objects of dynamic code that span more than an int holds, and a format field's index past it."""
def show(r, xs):
    print([x in r for x in xs])


def main():
    top = 2147483647
    r = range(-top, top, 1000000000)
    show(r, [-top, -top + 1000000000, 2000000000, top, 0])
    show(range(top, -top, -1500000000), [top, top - 1500000000, -top, 5])
    print(list(r[1:3]), list(r[::-1]), r[-1], r[1], list(r[-2:]), list(range(top, -top, -1500000000)[::2]))
    print(list(range(0, 100)[top - 1:top]), list(range(0, 100)[90:top:3]), range(-top, top, 2)[top - 3])
    for text in ("{0[4294967297]}", "{0[2147483648]}"):
        try:
            print(text.format(["x", "y"]))
        except (IndexError, ValueError):
            print("no such index")
    try:
        print(r[9])
    except IndexError as e:
        print(e)


main()
