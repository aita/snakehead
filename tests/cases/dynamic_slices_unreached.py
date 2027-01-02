# snakehead: mode=python
# A slice given to a class of the program beside a method that nothing calls, whose body cannot be compiled.
import re
R = re.compile("[a]")
class H:
    def __init__(self, items=None):
        self.h = []
    def never(self): return __debug__
    def __setitem__(self, name, val):
        self.last = name
    def clear(self, name):
        self.h[:] = [kv for kv in self.h if kv != name]
    def add(self, _name, **_params):
        self.h.append((_name, sorted(_params.items())))
h = H(); h.add("a", b=1); h.add("c"); h[1:2] = 3; h.clear("x"); print(h.last, h.h)
