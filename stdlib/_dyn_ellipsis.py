# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""The built-in Ellipsis of dynamic code: a module that has `...` as a value imports it from here (Syntax.Small_forms)."""


class ellipsis:
    __slots__ = ()

    def __repr__(self):
        return "Ellipsis"


Ellipsis = ellipsis()
