# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""copy.deepcopy makes lists, dicts and sets of its own for the fields of the copy, which take what is put into them; the fields of a
class that nothing copies keep their types."""
import copy


class Inner:
    def __init__(self, n):
        self.seen = [n]
        self.by_name = {"n": n}


class Settings:
    def __init__(self, names, pairs):
        self.names = names
        self.pairs = pairs
        self.marks = {1, 2}
        self.inner = Inner(len(names))
        self.rows = [[1.5], [2.5]]

    def total(self):
        n = 0
        for name in self.names:
            n += len(name) + self.pairs[name]
        return n


class Apart:
    """Nothing copies one."""

    def __init__(self, size):
        self.data = [0] * size

    def fill(self):
        for i in range(len(self.data)):
            self.data[i] += i
        return sum(self.data)


def main():
    was = Settings(["a", "bc"], {"a": 1, "bc": 2})
    shallow = copy.copy(was)
    deep = copy.deepcopy(was)
    shallow.names.append("a")
    deep.names.append("d")
    deep.pairs["d"] = 4
    deep.marks.add(3)
    deep.inner.seen.append(8)
    deep.inner.by_name["m"] = 9
    deep.rows[0].append(3.5)
    deep.extra = "later"
    for x in [was, shallow, deep]:
        print(x.names, x.pairs, sorted(x.marks), x.inner.seen, x.inner.by_name, x.rows, x.total())
    several = [copy.deepcopy(deep) for _ in range(2)]
    several[0].names.pop()
    print(several[0].names, several[1].names, several[1].extra, Apart(5).fill())


main()
