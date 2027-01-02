# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A name that a class's body may leave without a value, or deletes."""
class C:
    n = 0
    if n > 300: big = True
print(hasattr(C, "big"))
try: C.big
except AttributeError as e: print(e)
class A2: big = 5
class B2(A2):
    n = 0
    if n > 3: big = True
print(B2.big, B2().big)
class C3:
    n = 0
    if n > 300: big = True
c3 = C3()
try: print(c3.big)
except AttributeError as e: print(e)
print(getattr(c3, "big", 3))
class B4:
    x = 1
    y = x + 1
    del x
class C4(B4):
    pass
print(B4.y, hasattr(B4, "x"), C4.y)
try: B4.x
except AttributeError as e: print(e)
try: C4().x
except AttributeError as e: print(e)
class A4: x = 5
class E4(A4):
    x = 7
    z = x
    del x
print(E4.x, E4.z, E4().x)
class F4:
    a = b = 1
    del a, b
    c = 4
print(F4.c, hasattr(F4, "a"))
