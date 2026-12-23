# SPDX-License-Identifier: MIT
# snakehead: dynamic
"""_enum: the base class of an Enum in dynamic code.

`from enum import Enum` in a dynamic module (and at the REPL's prompt) means this class: a class
derived from it is an ordinary one whose members are its objects (compiler/lib/semantic/dynamic.ml
writes them as class attributes, and `__members__`, the dict of them by name). In typed code an
Enum is a value of the compiler's own. The names in `_x_` are for the code the compiler writes.
"""


class Enum:
    def __init__(self, member_name_, member_value_):
        self._name_ = member_name_
        self._value_ = member_value_

    @property
    def name(self) -> str:
        return self._name_

    @property
    def value(self):
        return self._value_

    def __repr__(self):
        return f"<{type(self).__name__}.{self._name_}: {self._value_!r}>"

    def __str__(self):
        return f"{type(self).__name__}.{self._name_}"

    def __hash__(self):
        return hash(self._name_)

    def __copy__(self):
        return self

    def __deepcopy__(self, memo):
        return self

    @staticmethod
    def _add_(members, member):
        """A new member: the earlier one of its value, where it only gives that another name."""
        for m in members.values():
            if m._value_ == member._value_:
                members[member._name_] = m
                return m
        members[member._name_] = member
        return member

    @staticmethod
    def _auto_(members):
        """auto(): one more than the largest value so far."""
        values = []
        for m in members.values():
            if not isinstance(m._value_, (int, float)):
                raise TypeError("unable to sort non-numeric values")
            values.append(m._value_)
        return max(values) + 1 if values else 1
