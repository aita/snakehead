# SPDX-License-Identifier: MIT
# snakehead: mode=python
def reads():
    return LATE


def other():
    return LATE2


class Box:
    def show(self):
        return LATE3


import early_b

LATE = [1]
LATE2 = [2]
LATE3 = [3]
tried = early_b.out + [reads(), other(), Box().show()]
