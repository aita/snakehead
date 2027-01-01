# SPDX-License-Identifier: MIT
# snakehead: dynamic
# A descriptor whose class stands in the class of a function
def t():
    class C:
        class desc:
            def __get__(self, ob, cls=None): return 42
        prop = desc()
    print(C().prop)
t()
