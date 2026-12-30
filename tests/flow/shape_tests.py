# SPDX-License-Identifier: MIT
# Tests that say what a name is: `is None`, the truth of a name, isinstance, a body that leaves, `and`, `or`,
# a conditional expression, an attribute read. No hints. What is assigned under a test has no more than the
# test lets through (flow_test.py):
# holds: first got = Leaf
# holds: label text = str
# holds: depth node = Branch
# holds: depth other = Leaf,NoneType
# holds: total n = Leaf
# holds: pick chosen = Leaf
# holds: pick fallback = Leaf
# holds: walk seen = Leaf
# holds: name_of who = Leaf
# holds: scan kept = Leaf
# holds: scan after = Leaf,NoneType


class Leaf:
    def __init__(self, name):
        self.name = name
        self.next = None


class Branch:
    def __init__(self, left, right):
        self.left = left
        self.right = right


def find(items, name):
    for it in items:
        if it.name == name:
            return it
    return None


def first(items, name):
    x = find(items, name)
    if x is None:
        raise KeyError(name)
    got = x
    return got


def label(leaf):
    text = leaf.name if leaf is not None else "nothing"
    return text


def depth(tree):
    if isinstance(tree, Branch):
        node = tree
        return 1 + max(depth(node.left), depth(node.right))
    other = tree
    return 0 if other is None else 1


def total(items, names):
    count = 0
    for name in names:
        x = find(items, name)
        if not x:
            continue
        n = x
        count += len(n.name)
    return count


def pick(items, a, b):
    x = find(items, a)
    y = find(items, b)
    chosen = x or y or items[0]
    fallback = items[0]
    if x is not None and y is not None:
        fallback = y
    return chosen, fallback


def walk(head):
    e = head
    out = []
    while e is not None:
        seen = e
        out.append(seen.name)
        e = e.next
    return out


def name_of(items, name):
    x = find(items, name)
    text = x.name
    who = x
    return text + who.name


def scan(rows):
    x = None
    for row in rows:
        x = None
        for it in row:
            x = it
        else:
            # (this break leaves the outer loop: what follows it in the block is under the test's other side,
            # what follows the loop is not)
            if x is None:
                break
            kept = x
            print(kept.name)
    after = x
    return after


def main():
    items = [Leaf("a"), Leaf("bb"), Leaf("ccc")]
    items[0].next = items[1]
    items[1].next = items[2]
    tree = Branch(Branch(items[0], None), items[2])
    print(first(items, "bb").name, label(items[0]), label(None), depth(tree), total(items, ["a", "zz", "ccc"]))
    c, f = pick(items, "zz", "ccc")
    print(c.name, f.name, walk(items[0]), name_of(items, "a"))
    print(scan([[items[0]], [items[1], items[2]], []]), scan([[items[0]]]).name)


main()
