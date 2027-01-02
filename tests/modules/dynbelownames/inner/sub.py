# SPDX-License-Identifier: MIT
# snakehead: mode=python
from . import other
class Bag(dict): pass
class Deep(other.Root):
    def get(self, k, d=None): return "deep"
