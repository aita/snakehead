# SPDX-License-Identifier: MIT
# snakehead: mode=python
from . import far, sub
import inner.sub as near
from .sub import Bag, Deep as Again
class Held:
    def __init__(self): self.n = 5
    def __iter__(self): return iter([1])
