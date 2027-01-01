# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A method hidden by a class in the body of a class below, and by a dataclass's field without a default."""

from dataclasses import dataclass


class A:
    def run(self):
        return "A.run"

    def go(self):
        return self.run()


class B(A):
    class run:
        def __init__(self):
            self.k = 1

        def __repr__(self):
            return "B.run()"


@dataclass
class C(A):
    run: object


def f():
    return "field"


print(A().go(), B().go(), B().run(), C(f).go(), C(f).run())
