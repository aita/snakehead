# SPDX-License-Identifier: MIT
# An int past 64 bits where a byte, a base or a code point is taken: CPython's ValueError
def show(what: int) -> None:
    big = 2**70
    try:
        if what == 0:
            print(bytes([1, big]))
        elif what == 1:
            print(bytearray([-big]))
        elif what == 2:
            b = bytearray(b"ab")
            b[0] = big
        elif what == 3:
            print(int("12", big))
        elif what == 4:
            print(int("12", -big))
        elif what == 5:
            print(big in b"ab")
        else:
            b = bytearray()
            b.append(big)
    except ValueError as e:
        print(what, e)


for i in range(7):
    show(i)
