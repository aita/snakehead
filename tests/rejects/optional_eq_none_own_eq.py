# error: 14:12: == on C | None is not supported yet: a class derived from C has an __eq__ of its own
# SPDX-License-Identifier: MIT
class C:
    pass


class S(C):
    def __eq__(self, other: object) -> bool:
        return not isinstance(other, C)


def none(c: C | None) -> bool:
    # S() == None is S.__eq__(None) under CPython: True
    return c == None  # noqa: E711


print(none(S()))
