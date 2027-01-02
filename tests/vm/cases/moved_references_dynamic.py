# snakehead: mode=python
"""moved_references.py's in dynamic code: fields, attributes set later, items, cells, iterators and tuples."""


class Node:
    def __init__(self, n):
        self.n = n
        self.text = "node " + str(n)
        self.next = None
        self.pair = (n, "pair " + str(n))


def turn_ring(ring, k):
    n = len(ring)
    carried = ring[0].text
    held = ring[0].pair
    late = getattr(ring[0], "late", None)
    for i in range(1, n):
        j = i * 7 % n
        ring[j].text, carried = carried, ring[j].text
        ring[j].pair, held = held, ring[j].pair
        ring[j].late, late = late, getattr(ring[j], "late", None)
    ring[0].text = carried
    ring[0].pair = held
    ring[0].late = late


def rows(n):
    return [[str(i * 100 + k) for k in range(5)] for i in range(n)]


def shuffle(table):
    carried = table[0][0]
    for i in range(len(table)):
        for k in range(5):
            table[i][k], carried = carried, table[i][k]
    table[0][0], carried = carried, table[0][0]
    return carried


def mixed(d, carried):
    for k in list(d):
        d[k], carried = carried, d[k]
    return carried


def grown(xs):
    for x in xs:
        yield x.text
        yield x.pair[1]


ring = [Node(i) for i in range(70)]
for i, x in enumerate(ring):
    x.late = {"n": "late " + str(i)}
table = rows(30)
d = {i if i % 2 else str(i): ["value " + str(i)] for i in range(40)}
lost = set()
carried = ["first"]
it = iter([])
for t in range(150):
    turn_ring(ring, t)
    lost.add(shuffle(table))
    carried = mixed(d, carried)
    if t % 10 == 0:
        it = map(lambda p: p[0] + p[1], zip(grown(ring), grown(ring)))
    next(it)
print(len(set(x.text for x in ring)), sum(x.pair[0] for x in ring), sorted(x.late["n"] for x in ring)[:4])
print(len(lost), sorted(c for r in table for c in r)[:6], sorted(v[0] for v in d.values())[:5], carried)
print(next(it))


class Slot:
    def __init__(self, n):
        self.text = "slot " + str(n)


def move_texts(slots, k):
    n = len(slots)
    first = slots[k % n]
    carried = first.text
    first.text = None
    for i in range(1, n):
        x = slots[(k + i * 7) % n]
        got = x.text
        x.text = carried
        carried = got
    first.text = carried


def move_members(sets, k):
    n = len(sets)
    carried = sets[k % n].pop()
    for i in range(1, n):
        s = sets[(k + i * 3) % n]
        got = s.pop()
        s.add(carried)
        carried = got
    sets[k % n].add(carried)


def cells(n):
    kept = "cell " + str(n)

    def change(new):
        nonlocal kept
        old, kept = kept, new
        return old
    return change


def move_cells(fs, carried):
    for f in fs:
        carried = f(carried)
    return carried


slots = [Slot(i) for i in range(71)]
sets = [{("member", i, str(i))} for i in range(50)]
fs = [cells(i) for i in range(40)]
carried = "cell -1"
for t in range(300):
    move_texts(slots, t)
    move_members(sets, t)
    carried = move_cells(fs, carried)
print(sorted(x.text for x in slots) == sorted("slot " + str(i) for i in range(71)))
print(sorted(m[1] for s in sets for m in s) == list(range(50)), all(m[2] == str(m[1]) for s in sets for m in s))
print(sorted([carried] + [f("") for f in fs])[:3])


def move_items(rows, k):
    n = len(rows)
    first = rows[k % n]
    carried = first[0]
    first[0] = None
    for i in range(1, n):
        x = rows[(k + i * 7) % n]
        got = x[0]
        x[0] = carried
        carried = got
    first[0] = carried


def move_popped(rows, k):
    n = len(rows)
    carried = rows[k % n].pop()
    for i in range(1, n):
        x = rows[(k + i * 5) % n]
        got = x.pop()
        x.append(carried)
        carried = got
    rows[k % n].append(carried)


class Popped:
    """Its iterator is an old one, which nothing holds once it is given."""

    def __init__(self, kept):
        self.kept = kept

    def __iter__(self):
        t = 0
        for i in range(40):
            t += i
        return self.kept.pop()


lists = [["row " + str(i)] for i in range(71)]
dicts = [{0: "dict " + str(i)} for i in range(71)]
stacks = [["stack " + str(i)] for i in range(71)]
for t in range(300):
    move_items(lists, t)
    move_items(dicts, t)
    move_popped(stacks, t)
for xs, name in ((lists, "row "), (dicts, "dict "), (stacks, "stack ")):
    print(sorted(x[0] for x in xs) == sorted(name + str(i) for i in range(71)))
kept = [iter(["kept " + str(i), "more"]) for i in range(600)]
got = []
while kept:
    for a, b, c in zip(Popped(kept), Popped(kept), Popped(kept)):
        got.append(a)
        break
    got.append(list(map(lambda a, b, c: a + b + c, Popped(kept), Popped(kept), Popped(kept)))[0])
print(len(got), got[:3], got[-1])
