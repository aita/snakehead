# snakehead: mode=python
"""Names without hints that have a type beside ones that have none: built-ins of values of one type, list
comprehensions, tuples that are walked, defaults read from variables. An int stays an int, a bool a bool,
and a tuple the object it is."""

COUNT = 3
RATE = 1.5
PAIR = (1, 2)
SHARED = [1]


def clamp(low, x, high):
    return max(low, min(x, high))


def smaller(a, b):
    return min(a, b)


def total(row):
    n = 0
    for v in row:
        n = n + v
    return n


def scaled(x, by=RATE, times=COUNT):
    return x * by * times


def same(t=PAIR):
    return t


def grown(xs=SHARED):
    xs.append(len(xs) + 1)
    return xs


class Box:
    def __init__(self, w=COUNT, h=RATE):
        self.w = w
        self.h = h
        self.cells = [i * w for i in range(3)]


COUNT = 10
mixed = 1
mixed = "text"
print(mixed)

# of one type, and of several
print(clamp(0, 5, 3), clamp(0.5, 0.25, 2.0), clamp(0, -1, 2))
print(smaller(1, 2.5), smaller(3, 2.5), smaller(True, 2), smaller(1, True), smaller("b", "a"), smaller(1, 1.0), smaller(1.0, 1))
print(max(2, 1), max(True, False), min([3, 1, 2]), max([True, False]), max(1, 2, 3), min(2.5, 1.5), max("x", "ab"))
print(sum([1, 2]), sum([True, True, False]), sum([0.5, 1]), sum([]), sum([1, 2], 0.5), sum(x > 1 for x in [1, 2, 3]))
print(round(2.5), round(2.567, 1), round(7), divmod(7, 2), divmod(7.5, 2), pow(2, 3), pow(2, -1), pow(2.0, 2))
print(sorted([3, 1, 2]), sorted([2, 1.5, True]), sorted("cab"), list(range(3)), any([0, 1]), all([]), str(True), chr(97), ord("a"), hex(255))
print(bytes([1, 2]), bytes((3, 4)), bytes(i * 2 for i in range(3)), bytearray((5,)), bytes(PAIR))

# a comprehension's list, given another type later
squares = [i * i for i in range(3)]
halves = [i / 2 for i in range(3)]
print(squares, halves, [i > 0 for i in range(2)])
squares.append(1.5)
halves.append(1)
squares.append(True)
print(squares, halves, sum(squares), max(squares))
grid = [[x * y for x in range(3)] for y in range(2)]
for row in grid:
    for i in range(3):
        row[i] += i
print(grid)
names = [n for n in ("a", "b")]
also = names
also.append("c")
print(names, also is names)
held = [names, 1]
held[0].append("d")
print(names, held)

# tuples walked, spread and kept
print(total((1, 2)), total((1, 2, 3)), total((1, 2.5)), total([True, True]))
for v in PAIR:
    print(v, end=" ")
for v in (1, 2.5, True, None, "s"):
    print(v, end=" ")
odd = (1, "one", 1.0)
for v in odd:
    print(v, end=" ")
print()
print([*PAIR, 3])
print([v * 2 for v in PAIR], list(zip(PAIR, "ab")), list(map(str, PAIR)), dict([PAIR]))
print(b"".join(bytes([v]) for v in PAIR), b"-".join([b"a", b"b"]), "".join(str(v) for v in PAIR))

# defaults: the values at the def
print(scaled(2), scaled(2, 3), scaled(2, times=1), scaled(1.0, 1, 1))
print(same() is PAIR, same() is same(), same((1, 2)) == PAIR, same("t"))
print(grown(), grown(), SHARED, grown() is SHARED, grown([]), SHARED)
b = Box()
print(b.w, b.h, b.cells, Box(2, 1).h, Box(2.5).w, Box(True).cells)


# a set or a dict made in place of values of no known type: the names beside it keep their types
def in_turn(items):
    order = list(range(len(items)))
    left = order[:]
    while len(left) > 1:
        order[len(left) - 1:] = order[len(left):] + order[len(left) - 1:len(left)]
        left = left[1:]
        yield tuple(items[i] for i in order)


for one in in_turn((3, "b", 2.5)):
    print(one, len(set(one[i] for i in range(3))), len(dict((one[i], i) for i in range(3))), len({one[i] for i in range(2)}))
