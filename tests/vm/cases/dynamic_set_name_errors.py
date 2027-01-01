# SPDX-License-Identifier: MIT
# snakehead: mode=python
# __set_name__ that raises, cmp_to_key() with another object, update_wrapper() and the attributes of functions
import functools, contextlib
def outer():
    class D:
        def __set_name__(self, o, n): 1 / 0
    class D2:
        def __set_name__(self): pass
    for k in 1, 2:
        try:
            if k == 1:
                class A: x = D()
            else:
                class A2: x = D2()
        except Exception as e: print(type(e).__name__, e, getattr(e, "__notes__", None))
        else: print("no")
outer()
key = functools.cmp_to_key(lambda a, b: a - b)
for ff in (lambda: key(3) > 1, lambda: 1 < key(3), lambda: key(1) == 2):
    try: print(ff())
    except Exception as e: print(type(e).__name__, e)
print(key(obj=3) == key(obj=3))
def f(): pass
def w(): pass
w.d = {}
functools.update_wrapper(w, f, ("attr",), ("d",)); print(w.d, w.__wrapped__ is f)
del w.d
for i in 1, 2:
    try: functools.update_wrapper(w, f, ("attr",), ("d",)); print("no")
    except AttributeError as e: print(e)
    w.d = 1
def attribs(**kw):
    def deco(func):
        for k, v in kw.items(): setattr(func, k, v)
        return func
    return deco
@contextlib.contextmanager
@attribs(foo="bar")
def baz(spam):
    """Whee!"""
    yield
print(baz.__name__, baz.foo, baz.__doc__)
f.known = 1
print("known" in dir(f), "foo" in dir(baz))
