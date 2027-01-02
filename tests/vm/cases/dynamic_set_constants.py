# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Equal set constants of a module are one object in CPython, whose order each of them shows.
def f():
    print({17, 9, 1})


print({1, 9, 17}, {True, 9, 17})
f()
print({1, True, 2}, {True, 1, 2}, {True, 2, 1.0})
print({1.0, 1, 2}, {1, 1.0, 2}, {2, 1.0, True})
print({True + 1, 9, 17}, {17, 9, 2}, {-True, 9, 17}, {17, 9, -1}, {not 1, 9, 17}, {17, 9, False})
print({True | False, 9, 17}, {17, 9, True}, {(1, 2.0), 3, 4}, {4, 3, (1.0, 2)}, {4, (1, 2.0), 3})
print({None, 1, 2}, {2, None, 1})
print({((1, 2) * 3,) * 2, 16, 8}, {8, 16, ((1, 2, 1, 2, 1, 2), (1, 2, 1, 2, 1, 2))})
# (past CPython's limits: no constant, and nothing here writes it out)
print(len({(((1,) * 256,) * 128,) * 128, 1, 2}))
