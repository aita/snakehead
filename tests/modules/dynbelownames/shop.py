# SPDX-License-Identifier: MIT
# snakehead: dynamic
class Bag:
    def __init__(self): self.items = [1]
    def __iter__(self): return iter(self.items)
    def get(self, k): return "bag " + k
class Thing(Bag):
    def __iter__(self): return iter([9])
