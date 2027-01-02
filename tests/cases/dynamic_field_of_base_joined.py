# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A field of a base class that a class below it gives another type: the next round reads the type for the class that has the
# field, or each finds the same again (tests/check_counts_test.py)
class State:
    def __init__(self):
        self.pending = False

    def is_pending(self):
        return self.pending

    def with_pending(self):
        self.pending = True
        return self


class Block(State):
    def __init__(self, link, initial, given):
        super().__init__()
        self.link = link
        self.pending = initial.is_pending()
        self.pending = given


def check(given: int) -> bool:
    return given > 0


x = [1, "a", None]
b = Block(None, State(), x[0])
c = Block(b, State().with_pending(), x[1])
print(b.pending, c.pending, c.link is b, check(3))
