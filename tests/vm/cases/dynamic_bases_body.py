# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Statements of the bodies of several bases run once; what they give is the class's own in a copy too."""
class B:
    table = {}
    for i in range(3): table[i] = i * i
    size = len(table)
    def get(self, k): return self.table[k], self.size, self.i
class C:
    n = 0
    n += 5
    if n > 3: big = True
    else: big = False
class D(B, C): pass
d = D(); print(d.get(2), d.n, d.big, D.size, D.table is B.table, D.n)
B.size = 10; C.n = 7; print(D.size, d.size, d.n, B().get(1))
class B2: x = 1
class C2: y = 2
class D2(B2, C2):
    t = []
    for q in (1, 2): t.append(q)
    a, b = 3, 4
print(D2.t, D2.a, D2().b, D2.x, D2().y, D2.q)
class A3:
    k = []
    k.append(1)
class B3(A3):
    k = []
    k.append(2)
class C3(A3):
    k = [3]
    k.append(4)
    z, w = 5, 6
class D3(B3, C3): pass
print(D3.k, D3.z, D3().w, D3.k is B3.k, C3.k, A3.k)
class E3(C3, B3): pass
print(E3.k, E3.k is C3.k)
log4 = []
class B4:
    log4.append("B")
    print("body")
    k = 1
    k2 = k + 1
    log4.append(k2)
    for i in range(2): pass
class C4: 
    y = 2
B4.k = 9
class D4(B4, C4): pass
class E4(B4, C4): i = 7
print(log4, D4.k, D4.k2, D4.i, E4.i, D4.y)
B4.k = 10; B4.i = 3; B4.k2 = 5
print(D4.k, D4.i, E4.i, D4.k2)
class B25:
    try: v = 1 // 0
    except ZeroDivisionError: v = 7
class C5: pass
class D5(B25, C5): pass
print(D5.v)
class B6:
    a = 1
    z = a + 1
    t = ([], 1)
    s = f"{a}"
class C6: pass
B6.a = 5

class D6(B6, C6): pass
print(D6.z, D6.a, D6.t is B6.t, D6.s)
