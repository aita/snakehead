# snakehead: mode=python
"""Protocols of another module: isinstance() by name and as values."""

from protos import Goes, HasX


class A:
    def __init__(self):
        self.x = 1


class B:
    def go(self):
        return memoryview(b"never run")


for p in [HasX, Goes]:
    print(p.__name__, isinstance(A(), p), isinstance(B(), p))
print(isinstance(A(), HasX), isinstance(A(), Goes))
