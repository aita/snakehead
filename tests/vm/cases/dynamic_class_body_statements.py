# SPDX-License-Identifier: MIT
# snakehead: mode=python
DEBUG = True
class C:
    """doc"""
    table = {}
    for i in range(3):
        table[i] = i * i
    "a text"
    a, b = 1, 2
    x = y = 5
    if DEBUG:
        level = 2
    else:
        level = 1
    x += 1
    names = [n for n in ("p", "q")]
    try:
        z = 1 // 0
    except ZeroDivisionError:
        z = "div"
    print("in body", x, level)
    def m(self): return self.x, C.table, self.level
print(C.table, C.i, C.a, C.b, C.x, C.y, C.level, C.names, C.z, C().m())
class D(C):
    level = 9
    if level > 5:
        big = True
print(D.big, D().m(), D.i)
log = []
class A:
    log.append("body")
    def f(self): return 1
class B(A):
    "doc"
    for _ in []: pass
print(log, A().f(), B().f(), B.__doc__)
