# SPDX-License-Identifier: MIT
# snakehead: mode=python
# An object that hashes by identity is not found under one whose __hash__ is a small int, though that one's __eq__ takes it
class Node:
    def __init__(self, n):
        self.n = n


class Same(Node):
    def __eq__(self, other):
        return isinstance(other, Node) and other.n == 1

    def __hash__(self):
        return self.n


nodes = [Node(1) for _ in range(50)]
d = {Same(i): i for i in range(60)}
s = set(d)
print(sum(1 for x in nodes if x in d), sum(1 for x in nodes if x in s), len(d))
for x in nodes:
    d[x] = -1
    s.add(x)
print(len(d), len(s), sum(1 for i in range(60) if d.get(i) is not None))
print(all(hash(x) == hash(x) and hash(x) >= 0 for x in nodes), len({hash(x) for x in nodes}), min(map(hash, nodes)) > 100000)
