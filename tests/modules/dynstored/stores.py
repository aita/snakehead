# SPDX-License-Identifier: MIT
# snakehead: mode=python
class A:
    def run(self, x: int) -> str:
        return "A.run"

    def calls(self) -> str:
        return self.run(2)


def other(x):
    return "other"


def change(o):
    o.run = other
