# SPDX-License-Identifier: MIT AND PSF-2.0
"""abc: abstract base classes.

A class with a method decorated @abstractmethod cannot be instantiated until a subclass
implements every abstract method: CPython's TypeError (for an ABC), which Snakehead reports when
compiling, as mypy does (the compiler knows these two names, Stdmods). An abstract method's body
may only say that it is abstract (`...`, pass, a docstring, raise NotImplementedError): compiled,
it raises NotImplementedError, which only a call through super() could reach. Not yet
(COMPILER.md, Not yet): ABCMeta, register(), abstract properties and class methods.

The docstrings of ABC and abstractmethod are CPython 3.14's Lib/abc.py, which says:
Copyright 2007 Google, Inc. All Rights Reserved.
Licensed to PSF under a Contributor Agreement.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: a note where Snakehead is narrower.
"""

__all__ = ["ABC", "abstractmethod"]


class ABC:
    """Helper class that provides a standard way to create an ABC using
    inheritance.
    """
    # The base of abstract classes: its subclasses' abstract methods must be implemented
    # before they are instantiated.


def abstractmethod[F](funcobj: F, /) -> F:
    """A decorator indicating abstract methods.

    Requires that the metaclass is ABCMeta or derived from it.  A
    class that has a metaclass derived from ABCMeta cannot be
    instantiated unless all of its abstract methods are overridden.
    The abstract methods can be called using any of the normal
    'super' call mechanisms.  abstractmethod() may be used to declare
    abstract methods for properties and descriptors.

    Usage:

        class C(metaclass=ABCMeta):
            @abstractmethod
            def my_abstract_method(self, arg1, arg2, argN):
                ...

    Snakehead: there is no ABCMeta; a class derives from ABC instead.
    """
    return funcobj
