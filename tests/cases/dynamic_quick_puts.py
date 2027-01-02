# snakehead: mode=python
# The quick way of a function that stores into a list (docs/design/quick-functions.md): the store waits for the last
# test, and what comes after it reads no item.


class Item:
    def __init__(self, n):
        self.n = n


class Room:
    """Grows seldom: append's common way needs no frame."""

    def __init__(self):
        self.items = None
        self.used = 0

    def append(self, item):
        if self.items is None:
            self.items = [None] * 2
        elif self.used >= len(self.items):
            more = [None] * (2 * len(self.items))
            for i in range(len(self.items)):
                more[i] = self.items[i]
            self.items = more
        self.items[self.used] = item
        self.used += 1

    def put(self, at, item):
        if self.items is None:
            print("no items yet", [at])
        self.items[at] = item
        self.used = at

    def move(self, a, b):
        if a == b:
            print("the same place", [a])
        self.items[a] = self.items[b]
        return self.items[a]

    def twice(self, at, item, other):
        if other is None:
            print("nothing", [at])
        self.items[at] = item
        self.items[-1] = other
        self.used += 1
        return self.items[at]


class Numbers:
    def __init__(self, n):
        self.of = [0] * n
        self.count = 0

    def add(self, at, x):
        if x < 0:
            print("below", [x])
        self.of[at] = self.of[at] + x
        self.count += x
        return self.count


def names(room):
    return [None if x is None else x.n for x in room.items]


room = Room()
try:
    room.put(0, Item(0))
except TypeError as e:
    print("TypeError", e)
print(room.used)
for i in range(9):
    room.append(Item(i))
print(names(room), room.used)
room.put(3, Item(33))
room.put(-1, Item(99))
print(names(room), room.used)
for at in (16, -17, 1000):
    try:
        room.put(at, Item(at))
    except IndexError as e:
        print("IndexError", e, room.used)
print(room.move(1, 3).n, room.move(2, 2).n, names(room))
print(room.twice(4, Item(44), Item(55)).n, names(room), room.used)
# (the two stores are to one place)
print(room.twice(-1, Item(66), Item(77)).n, names(room), room.used)
print(room.twice(15, Item(66), None), names(room), room.used)
try:
    room.twice(20, Item(1), Item(2))
except IndexError as e:
    print("IndexError", e, room.used)

many = Numbers(3)
for i in range(12):
    many.add(i % 3, i)
print(many.of, many.count, many.add(-1, 5), many.add(0, -2), many.of)
print(many.add(1, 2**61), many.add(1, 2**61), many.add(1, 2**61), many.of)
try:
    many.add(3, 1)
except IndexError as e:
    print("IndexError", e, many.count)

# two rooms with one list
other = Room()
other.items = room.items
other.used = 0
other.append(Item(-1))
print(names(room)[:3], room.move(0, 1).n, names(other)[:3])
