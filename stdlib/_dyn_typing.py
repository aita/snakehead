# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""typing for dynamic code: TypeVar(), whose value only hints name (compiler/ocaml/src/syntax/twins.ml)."""


class TypeVar:
    def __init__(self, name, *constraints, bound=None, covariant=False, contravariant=False, infer_variance=False, default=None):
        self.__name__ = name

    def __repr__(self):
        return "~" + self.__name__
