# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""functools.singledispatchmethod of dynamic code (compiler/ocaml/src/syntax/method_forms.ml): the classes that a method's
implementations are for.
"""

from _dyn_functools import singledispatch


class Classes:
    def __init__(self, *classes):
        self.found = singledispatch(lambda: 0)
        for n, cls in enumerate(classes):
            self.found.register(cls, lambda n=n: n + 1)

    def of(self, name, args):
        """Which implementation a call is for: 0, the one for any object, or the place of its class"""
        if not args:
            raise TypeError(f"{name} requires at least 1 positional argument")
        return self.found.dispatch(type(args[0]))()
