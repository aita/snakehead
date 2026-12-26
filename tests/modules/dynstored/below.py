# SPDX-License-Identifier: MIT
# snakehead: dynamic
from stores import A


class B(A):
    calls = 5


def show(o):
    print(o.run(1), o.calls if type(o) is B else o.calls())
