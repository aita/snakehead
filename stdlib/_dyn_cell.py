# SPDX-License-Identifier: MIT
# snakehead: dynamic
"""A variable that a nested generator of dynamic code shares with the functions around it (compiler/ocaml/src/syntax/cells.ml)."""


class cell:
    def __init__(self, name):
        self._snk_name = name

    def __getattr__(self, attr):
        raise NameError(f"cannot access free variable '{self._snk_name}' where it is not associated with a value in enclosing scope")
