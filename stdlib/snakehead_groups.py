# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: mode=python
"""The built-in BaseExceptionGroup and ExceptionGroup, and what a try with except* asks: a module that has one of them imports it from
here (compiler/ocaml/src/syntax/except_star.ml). Dynamic code, as an exception's class and a condition are any value; a typed module
uses the same classes.

That an ExceptionGroup is an Exception too, its second base, the compiler and the runtimes know by its name (Hir.subclass). What the
report of an uncaught group shows is held by the runtime (snakehead_group_parts.py).

CPython 3.14's Objects/exceptions.c (BaseExceptionGroup_new and its methods, _PyExc_PrepReraiseStar) and Python/ceval.c
(_PyEval_ExceptionGroupMatch) in Python; the public docstrings are its too. Copyright (c) 2001 Python Software Foundation; All Rights
Reserved. Used under the PSF License Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: in Python, with the conditions as tests of a value each."""

from typing import Callable

from snakehead_group_parts import as_tuple, copy_metadata, handle, handled, same_metadata, set_rest


class BaseExceptionGroup(BaseException):
    """A combination of multiple unrelated exceptions."""

    def __init__(self, message, exceptions, /) -> None:
        super().__init__(message, exceptions)
        if not isinstance(message, str):
            given = "None" if message is None else type(message).__name__
            raise TypeError(f"BaseExceptionGroup.__new__() argument 1 must be str, not {given}")
        if isinstance(exceptions, (dict, set, frozenset)) or not hasattr(exceptions, "__getitem__"):
            raise TypeError("second argument (exceptions) must be a sequence")
        if len(exceptions) == 0:
            raise ValueError("second argument (exceptions) must be a non-empty sequence")
        items: list[BaseException] = []
        only = True
        for i, item in enumerate(exceptions):
            if not isinstance(item, BaseException):
                raise ValueError(f"Item {i} of second argument (exceptions) is not an exception")
            if not isinstance(item, Exception):
                only = False
            items.append(item)
        if not only and isinstance(self, Exception):
            if type(self) is ExceptionGroup:
                raise TypeError("Cannot nest BaseExceptions in an ExceptionGroup")
            raise TypeError(f"Cannot nest BaseExceptions in '{type(self).__name__}'")
        set_rest(_rest_of)
        self._snk_message: str = message
        self._snk_exceptions: tuple[BaseException, ...] = as_tuple(self, message, items)
        self._snk_given: str = "[" if isinstance(exceptions, list) else "(" if isinstance(exceptions, tuple) else repr(exceptions)

    @property
    def message(self) -> str:
        """exception message"""
        return self._snk_message

    @property
    def exceptions(self) -> tuple[BaseException, ...]:
        """nested exceptions"""
        return self._snk_exceptions

    def derive(self, excs, /):
        return make_group(self._snk_message, excs)

    def split(self, condition, /):
        types = _is_types(condition)
        return _split(self, types, condition, True)

    def subgroup(self, condition, /):
        types = _is_types(condition)
        return _split(self, types, condition, False)[0]

    # (what typed code calls for the two: Check.method_call_of)
    def _snk_typed_split(self, condition, /) -> "tuple[BaseExceptionGroup | None, BaseExceptionGroup | None]":
        taken, left = self.split(condition)
        a: BaseExceptionGroup | None = taken
        b: BaseExceptionGroup | None = left
        return a, b

    def _snk_typed_subgroup(self, condition, /) -> "BaseExceptionGroup | None":
        taken: BaseExceptionGroup | None = self.subgroup(condition)
        return taken

    def __str__(self) -> str:
        n = len(self._snk_exceptions)
        return f"{self._snk_message} ({n} sub-exception{'' if n == 1 else 's'})"

    def __repr__(self) -> str:
        texts = ", ".join([repr(e) for e in self._snk_exceptions])
        if self._snk_given == "[":
            texts = "[" + texts + "]"
        elif self._snk_given == "(":
            texts = "(" + texts + (",)" if len(self._snk_exceptions) == 1 else ")")
        else:
            texts = self._snk_given
        return f"{type(self).__name__}({self._snk_message!r}, {texts})"


class ExceptionGroup(BaseExceptionGroup):
    pass


def make_group(message, exceptions, /):
    """BaseExceptionGroup(message, exceptions): an ExceptionGroup where each of them is an Exception."""
    try:
        for e in exceptions:
            if not isinstance(e, Exception):
                return BaseExceptionGroup(message, exceptions)
    except TypeError:
        pass
    return ExceptionGroup(message, exceptions)


def _is_exception_class(x) -> bool:
    return isinstance(x, type) and issubclass(x, BaseException)


def _is_types(condition) -> bool:
    """Whether the condition of split() or subgroup() is a class or a tuple of classes, and no function."""
    if isinstance(condition, tuple):
        for t in condition:
            if not _is_exception_class(t):
                break
        else:
            return True
    elif isinstance(condition, type):
        if issubclass(condition, BaseException):
            return True
    elif callable(condition):
        return False
    raise TypeError("expected an exception type, a tuple of exception types, or a callable (other than a class)")


def _split(e, types, condition, with_rest):
    """Those of e that the condition takes, as a group or e itself, and those it does not; None for none
    (exceptiongroup_split_recursive)."""
    if (isinstance(e, condition) if types else condition(e)):
        return e, None
    if not isinstance(e, BaseExceptionGroup):
        return None, e
    taken = []
    left = []
    for item in e.exceptions:
        a, b = _split(item, types, condition, with_rest)
        if a is not None:
            taken.append(a)
        if with_rest and b is not None:
            left.append(b)
    return _part(e, taken), _part(e, left)


def _rest_of(group: BaseException, taken: Callable[[BaseException], bool]) -> BaseException | None:
    rest: BaseException | None = group.split(taken)[1] if isinstance(group, BaseExceptionGroup) else None
    return rest


def _part(group, items):
    """A group of the items, with what the whole one has (exceptiongroup_subset)."""
    if not items:
        return None
    part = group.derive(items)
    if not isinstance(part, BaseExceptionGroup):
        raise TypeError("derive must return an instance of BaseExceptionGroup")
    copy_metadata(group, part)
    return part


def _leaves(e, found) -> None:
    if isinstance(e, BaseExceptionGroup):
        for item in e.exceptions:
            _leaves(item, found)
    else:
        found.append(id(e))


class Star:
    """What the clauses of a try with except* have taken of the exception that its body raised."""

    def __init__(self) -> None:
        whole = handled()
        self.whole = whole
        self.rest = whole
        self.raised = []

    def takes(self, types) -> bool:
        """Whether the clause of these types takes some of what is left: that is the exception being handled then
        (_PyEval_ExceptionGroupMatch)."""
        for t in types if isinstance(types, tuple) else (types,):
            if not _is_exception_class(t):
                raise TypeError("catching classes that do not inherit from BaseException is not allowed")
            if issubclass(t, BaseExceptionGroup):
                raise TypeError("catching ExceptionGroup with except* is not allowed. Use except instead.")
        return self._snk_take(True, types)

    def takes_those(self, test) -> bool:
        """The same of the exceptions that the test is true of."""
        return self._snk_take(False, test)

    def _snk_take(self, by_class, types) -> bool:
        e = self.rest
        if e is None:
            return False
        if (isinstance(e, types) if by_class else types(e)):
            taken = e if isinstance(e, BaseExceptionGroup) else make_group("", (e,))
            self.rest = None
        elif isinstance(e, BaseExceptionGroup):
            pair = e.split(types)
            if not isinstance(pair, tuple):
                raise TypeError(f"{type(e).__name__}.split must return a tuple, not {type(pair).__name__}")
            if len(pair) < 2:
                raise TypeError(f"{type(e).__name__}.split must return a 2-tuple, got tuple of size {len(pair)}")
            taken = pair[0]
            self.rest = pair[1]
        else:
            return False
        if taken is None:
            return False
        handle(taken)
        return True

    def failed(self, e) -> None:
        """A clause ended with e."""
        self.raised.append(e)

    def ends(self) -> bool:
        """Whether something is left to raise, which is the exception being handled then (_PyExc_PrepReraiseStar)."""
        left = self._snk_left()
        if left is None:
            return False
        handle(left)
        return True

    def _snk_left(self):
        whole = self.whole
        if not isinstance(whole, BaseExceptionGroup):
            return self.raised[0] if self.raised else self.rest
        raised = []
        kept = []
        for e in [*self.raised, self.rest]:
            if e is None:
                continue
            if same_metadata(e, whole):
                _leaves(e, kept)
            else:
                raised.append(e)
        again = _split(whole, False, lambda e: id(e) in kept, False)[0] if kept else None
        if not raised:
            return again
        if again is not None:
            raised.append(again)
        return make_group("", raised) if len(raised) > 1 else raised[0]
