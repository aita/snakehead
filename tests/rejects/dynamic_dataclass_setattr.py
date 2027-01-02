# error: 5:1: a dataclass with a __setattr__ of its own or of a base class is not supported yet
# snakehead: mode=python
from dataclasses import dataclass
@dataclass
class Q:
    x: int
    def __setattr__(self, n, v): super().__setattr__(n, v)
