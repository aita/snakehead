# SPDX-License-Identifier: MIT
# snakehead: dynamic
# Equal set constants of a module are one object in CPython, whose order each of them shows.
def f():
    print({17, 9, 1})


print({1, 9, 17}, {True, 9, 17})
f()
