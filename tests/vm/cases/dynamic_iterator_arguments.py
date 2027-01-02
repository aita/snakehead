# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""An object with a __next__ of the program's given to itertools."""
from itertools import islice, chain, pairwise, batched, product, repeat, tee
class It:
    def __init__(self): self.n = 0
    def __iter__(self): return self
    def __next__(self):
        self.n += 1
        return self.n
c = chain([1], [2])
print(list(islice(c, 1)))
print(list(islice(chain([1], [2]), 1)))
print(list(islice(It(), 3)), next(pairwise(It())))
