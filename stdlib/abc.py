# SPDX-License-Identifier: MIT
"""abc: abstract base classes.

A class with a method decorated @abstractmethod cannot be instantiated until a subclass
implements every abstract method: CPython's TypeError (for an ABC), which Snakehead reports when
compiling, as mypy does (the compiler knows these two names, Stdmods). An abstract method's body
may only say that it is abstract (`...`, pass, a docstring, raise NotImplementedError): compiled,
it raises NotImplementedError, which only a call through super() could reach. Not yet
(COMPILER.md, Not yet): ABCMeta, register(), abstract properties and class methods.
"""

__all__ = ["ABC", "abstractmethod"]


class ABC:
    """The base of abstract classes: its subclasses' abstract methods must be implemented
    before they are instantiated."""


def abstractmethod[F](funcobj: F, /) -> F:
    """A decorator marking an abstract method."""
    return funcobj
