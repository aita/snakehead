# error: 16:11: != on C | None is not supported yet: C, or a class derived from it, has an __ne__ of its own
# SPDX-License-Identifier: MIT
class C:
    pass


class S(C):
    def __ne__(self, other: object) -> bool:
        return False


def differs(c: C | None) -> bool:
    # S() != None is S.__ne__(None) under CPython: False
    if c == None:  # noqa: E711
        return False
    print(c != None)  # noqa: E711
    return True


print(differs(S()))
