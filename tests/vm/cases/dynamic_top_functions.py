# SPDX-License-Identifier: MIT
# snakehead: mode=python
# The names of functions made at a module's top, in no function: a lambda, a def in a block.
def shown(f):
    return repr(f).split(" at ")[0]


h = lambda x: x
print(shown(h), h.__qualname__, h.__name__)
try:
    h()
except TypeError as e:
    print(e)
if h(1):

    def q(a):
        def inner():
            return a

        return inner

    print(shown(q), shown(q(1)), q.__qualname__)
    fs = [q]
    try:
        fs[0]()
    except TypeError as e:
        print(e)
for f in [lambda: 1, lambda: 2]:
    print(shown(f), f())
