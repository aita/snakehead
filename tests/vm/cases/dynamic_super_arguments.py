# SPDX-License-Identifier: MIT
# snakehead: mode=python
# super().__init__() with arguments that a *args, a **kwargs or nothing takes
class A:
    def __init__(self, a, *r, k=1, **kw): print(a, r, k, kw)
class A2:
    def __init__(self, first=0, *rest): print(first, rest)
class B(A):
    def __init__(self): super().__init__(1, 2, 3, z=4)
class C(A):
    def __init__(self): super().__init__(z=4)
class D(A2):
    def __init__(self): super().__init__(1, 2, 3)
class E(A2):
    def __init__(self): super().__init__(1, x=3)
for c in B, C, D, E:
    try: c()
    except TypeError as e: print(e)
