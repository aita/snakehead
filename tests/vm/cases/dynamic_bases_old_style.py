# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Each base's __init__ called by the base's name; private names, class attributes, a property and class methods of the second base."""
class P:
    def __init__(self, x):
        self.x = x
        self.__hidden = x * 2

    def hidden(self):
        return self.__hidden


class Q:
    items = []
    count = 0

    def __init__(self, y):
        self.y = y
        self.__hidden = y * 3

    def hidden_q(self):
        return self.__hidden

    def put(self, v):
        self.items.append(v)

    @classmethod
    def make(cls):
        return cls.__name__

    @staticmethod
    def twice(v):
        return v * 2

    @property
    def total(self):
        return self.x + self.y


class R(P, Q):
    def __init__(self, x, y):
        P.__init__(self, x)
        Q.__init__(self, y)

    def __repr__(self):
        return f"R({self.x}, {self.y})"


r = R(1, 2)
print(r, r.hidden(), r.hidden_q(), r.total, r.make(), R.make(), Q.make(), r.twice(4), R.twice(5))
r.put(1)
Q(1).put(2)
print(Q.items, r.items, R.items, R.count)
r.count += 1
print(r.count, Q.count, R.count)
