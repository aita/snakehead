"""Functions without hints that the module's top calls: each reads the variables the top gave a
value before the call, one a loop may leave unassigned too."""


class Bag:
    def __init__(self, items):
        self.items = items

    def size(self):
        return len(self.items)


bag = Bag([1, 2, 3])
total = 0
low, high = 1, 5


def add(n):
    global total
    total += n + bag.size()
    return total


def widen(by):
    global high
    high = high + by
    return high - low


print(add(2), add(3), total, widen(4))
for a in [1, 2]:
    c = a * 2
    d = c + 1


def last():
    return a + c + d


print(last(), bag.size())
