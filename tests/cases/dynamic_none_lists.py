# snakehead: mode=python
"""Lists that start as None: [None] * n, [None, None], [None for _ in range(n)], in a field that is None first too;
the first store of another value says what they hold."""
class D:
    def __init__(self, n): self.n = n; self.next = None
class Piles:
    def __init__(self): self.piles = None; self.count = 0
    def push(self, d, i):
        top = self.piles[i]
        if top is not None and d.n >= top.n: raise Exception("big")
        d.next = top
        self.piles[i] = d
    def pop(self, i):
        top = self.piles[i]
        if top is None: raise Exception("empty")
        self.piles[i] = top.next
        top.next = None
        return top
    def go(self):
        self.piles = [None, None, None]
        for i in range(5, 0, -1): self.push(D(i), 0)
        self.push(self.pop(0), 1)
        return self.piles[1].n, self.piles[2] is None
print(Piles().go())
class Late:
    def __init__(self): self.v = None
    def go(self):
        self.v = []
        self.v.append(3)
        return len(self.v)
print(Late().go())
class Cells:
    def __init__(self, n):
        self.cells = [None for _ in range(n)]
        self.rows = None
    def fill(self):
        for i in range(len(self.cells)): self.cells[i] = i * 2
        self.rows = {}
        self.rows["a"] = [1]
        return len(self.cells), self.cells[1] + self.cells[2]
def table(n):
    t = [None for _ in range(n)]
    for i in range(n): t[i] = str(i)
    return t
def early(n):
    xs = [None] * n
    try: print(xs[0] + 1)
    except TypeError as e: print(e)
    xs[0] = 1
    print(xs[0] + 1, xs)
def leaf(n): return [None] * n
c = Cells(4)
print(c.fill(), c.cells, c.rows, table(3), len(leaf(3)), leaf(2))
g = Cells(2)
print(g.cells, g.rows)
try: g.rows["x"]
except TypeError as e: print(e)
early(2)


# (a list of what the function itself gives)
def build(depth):
    if depth == 1:
        return [None] * 3
    arr = [None] * 4
    for i in range(4):
        arr[i] = build(depth - 1)
    return arr


tree = build(3)
print(tree, len(tree[0]), tree[1][2] is None)
