# SPDX-License-Identifier: MIT
# A function whose last statement is `while True` ends without a return where a break leaves that loop: one in the else of an
# inner loop, a with, a try, its handler or its finally, a match. One in an inner loop's body leaves the inner loop alone.


class P:
    pass


class Held:
    def __enter__(self):
        return self

    def __exit__(self, a, b, c):
        return False


def for_else(k):
    while True:
        for x in k:
            pass
        else:
            break
        return "a"


def while_else(k):
    while True:
        while k:
            k = k[1:]
        else:
            break
        return "a"


def in_try(k):
    while True:
        try:
            k.append(1)
        except AttributeError:
            break
        finally:
            k = []
        return "a"


def in_with(k):
    while True:
        with Held():
            if not k:
                break
        return "a"


def in_match(k):
    while True:
        match len(k):
            case 0:
                break
            case _:
                return "a"


def inner_only(k):
    while True:
        for x in k:
            break
        return "a"


def fo(p: P | None) -> int:
    return 0 if p is None else 1


print(fo(for_else([])), fo(while_else([])), fo(in_try(())), fo(in_with([])), fo(in_match([])))
got = inner_only([1])
print(got)
