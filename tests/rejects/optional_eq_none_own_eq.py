# error: 14:12: == with a value that may be None asks S.__eq__, which is not known to answer NotImplemented or False for None: not supported yet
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
