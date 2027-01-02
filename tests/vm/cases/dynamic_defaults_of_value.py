# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A function value whose defaults its type does not say, called with fewer arguments
def outer(k):
    def inner(a=k + 1):
        return a
    return inner
def main():
    print(outer(1)(), outer(5)(), outer(5)(0))
main()
g = outer(1); print(g(), g(4))
def m2():
    h = outer(3)
    print(h())
    try: h(1, 2, 3)
    except TypeError as e: print(e)
m2()
