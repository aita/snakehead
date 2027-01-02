# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Exception classes whose __init__ takes *args and **kwargs: args as BaseException.__new__ and __init__ give them."""
class E1(ValueError):
    def __init__(self, *args: object, code=None):
        super().__init__(*args)
        self.code = code
class E2(E1): pass
class E3(E1):
    def __init__(self, *args, **kw):
        super().__init__(*args, **kw)
        self.b = 1
class E4(Exception):
    def __init__(self, a, *rest):
        self.a = a
        self.n = len(self.args)
class E5(E4):
    def __init__(self, *args):
        super().__init__(*args)
        self.after = self.args
class E6(Exception):
    def __init__(self, msg, *args, **kw):
        super().__init__(msg % args, **kw)
for f in (lambda: E1(), lambda: E1("a", code=3), lambda: E2("a", 2, code=3), lambda: E3("a", code=3), lambda: E4(1, 2, 3), lambda: E4(1), lambda: E5(4, 5), lambda: E6("%s-%s", 1, 2)):
    try: raise f()
    except Exception as e: print(type(e).__name__, str(e), repr(e), e.args, vars(e))
try: E6("x", k=1)
except TypeError as e: print(e)
