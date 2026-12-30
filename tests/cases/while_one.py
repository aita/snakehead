# SPDX-License-Identifier: MIT
"""`while 1:` is `while True:`: only a break leaves it, so nothing need follow it."""


def past(n: int) -> int:
    while 1:
        n += 1
        if n > 3:
            return n


def halved(n: int) -> int:
    while 0x10:
        if n % 2:
            break
        n //= 2
    else:
        print("never here")
    return n


def bound() -> str:
    while 2:
        word = "bound in the loop"
        break
    return word


def never() -> str:
    while 0:
        print("never here")
    else:
        return "not run"


print(past(1), halved(24), bound(), never())
