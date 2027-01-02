# SPDX-License-Identifier: MIT
# snakehead: mode=python
# What an error of a call says of the function: its __module__, as it is now
def f(**kwargs): pass
def g(a, b): pass
f.__module__ = 'some.module'
d = {'a': 1}
def t(h):
    try: h()
    except TypeError as e: print(e)
t(lambda: f(**d, **{'a': 2})); t(lambda: f(**{"a": 1}, a=2)); t(lambda: f(**d, **3)); t(lambda: g(1)); t(lambda: f(**{"b": 1}, **{"c": 2}))
f.__module__ = None
t(lambda: f(**d, **{'a': 2}))
f.__module__ = "builtins"
t(lambda: f(**d, **{'a': 2}))
