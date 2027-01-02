# SPDX-License-Identifier: MIT
# snakehead: mode=python
shared = [1]


class T:
    def __init__(self):
        self.count = 0
        self.xs = [1]


t = T()


def get():
    return shared
