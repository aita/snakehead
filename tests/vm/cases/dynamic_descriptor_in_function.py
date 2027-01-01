# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A descriptor in a class of a function
class D:
    def __set_name__(self, o, n): print("name", n, o.__name__)
class T(D):
    def __get__(self, o, c=None): return 5
def g():
    class A:
        x = D()
        y = T()
    print("made")
    return A
print(g().y)
