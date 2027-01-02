# snakehead: mode=python
"""A copy of x.__dict__ is a dict of its own: a change of it is none of x's, and a change of x none of its."""

import copy


class C:
    def __init__(self):
        self.a = 1
        self.b = [2]

    def __reduce__(self):
        return (C, (), self.__dict__)

    def __setstate__(self, state):
        self.__dict__.update(state)


c = C()
for d in (copy.copy(c.__dict__), copy.deepcopy(c.__dict__), copy.deepcopy(vars(c))):
    d["a"] = 5
    print(d, c.a, d["b"] is c.b)
c.a = 7
e = copy.deepcopy(c)
print(e.a, e.b, e.b is c.b)
