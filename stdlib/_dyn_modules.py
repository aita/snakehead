# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A module as a value of dynamic code (Module_values): an object that gives the module's names."""


class module:
    # (so that `m.x = 1` is an error, which the module itself would not see, and vars(m) too)
    __slots__ = ("__name__", "_snk_get")

    def __init__(self, name, get):
        self.__name__ = name
        self._snk_get = get

    def __getattr__(self, name):
        return self._snk_get(name)

    def __repr__(self):
        return f"<module {self.__name__!r}>"


_made = {}


def module_of(name, get, session=False):
    """The object of a module: one, wherever it is read. session: the REPL's, whose `get` has more names than before."""
    found = _made.get(name)
    if found is None:
        found = _made[name] = module(name, get)
    elif session:
        found._snk_get = get
    return found
