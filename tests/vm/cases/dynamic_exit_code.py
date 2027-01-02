# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""SystemExit.code and StopIteration.value of any type, read of a known exception and of an Any."""


def code(e):
    return e.code


print(code(SystemExit(2.5)), code(SystemExit("a", "b")), code(SystemExit()))


class C:
    code = 3


print(code(C()))


def value(e):
    return e.value


try:
    next(iter([]))
except StopIteration as e:
    print(value(e), e.value)
print(value(StopIteration(4, 5)))
try:
    raise SystemExit([1])
except SystemExit as e:
    print(e.code, code(e))
