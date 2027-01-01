# SPDX-License-Identifier: MIT AND PSF-2.0
"""contextlib (C7, SPEC.md 4.2): contextmanager, closing, nullcontext and suppress.

@contextmanager is a decorator the compiler knows (Syntax.Ctxmgr): it turns the decorated
generator function into its generator and a function of the same parameters that gives a
_GeneratorContextManager of it, whose __enter__ runs the generator to its yield and whose
__exit__ throws the body's exception into it at the yield, as CPython's does. The function
below is only its type, for mypy (a ParamSpec, which compiled code does not have); any other
use of it is a compile-time error. nullcontext() with no argument is _NullContext() (typeshed's
overload of __init__ giving a nullcontext[None]; overloaded methods and None as a type argument
are not supported yet).

Narrower than typeshed: closing takes a _SupportsClose (a Protocol whose close() returns None
where typeshed's returns object: `object` is not a type annotations may name yet, and a
Protocol method's result must be the same as the implementation's) and keeps its argument's
type. Not yet (SPEC.md 3.4): ExitStack,
the async forms (with async with), chdir,
AbstractContextManager and ContextDecorator (a context manager as a function decorator).

_GeneratorContextManager, closing, nullcontext and suppress, and the public docstrings, are
adapted from CPython 3.14's Lib/contextlib.py. Copyright (c) 2001 Python Software Foundation;
All Rights Reserved. Used under the PSF License Agreement, with the rest of CPython's LICENSE
(stdlib/LICENSE-CPYTHON in this repository). Changes: type annotations; the generator
made by the decorated function's caller (Syntax.Ctxmgr) instead of by the class from the
function and its arguments, so no _recreate_cm; __exit__ always given the exception object
(SPEC.md 4.2), so no typ() for a value of None; `exc.__traceback__ = traceback` written
exc.with_traceback(traceback); suppress's classes tested one by one.
"""

from collections.abc import Callable, Generator, Iterator
from types import TracebackType
from typing import Protocol

from snakehead_group_parts import group_size, rest_of

# The names starting with _ are not in CPython's __all__ (typeshed's _SupportsClose is not in
# CPython at all): here the rewritten @contextmanager functions and nullcontext() calls of other
# modules import them, and closing's signature names _SupportsClose, which only names in
# __all__ allow (a C++ module exports those alone), so `from contextlib import *` binds them too
__all__ = ["contextmanager", "closing", "nullcontext", "suppress", "redirect_stdout", "redirect_stderr", "_Redirectable",
           "_GeneratorContextManager", "_GeneratorContextManagerNone", "_NullContext", "_SupportsClose"]


class _GeneratorContextManager[T]:
    """What a @contextmanager function gives: a context manager over its generator."""

    def __init__(self, gen: Generator[T, None, None]) -> None:
        self.gen = gen

    def __enter__(self) -> T:
        try:
            return next(self.gen)
        except StopIteration:
            raise RuntimeError("generator didn't yield") from None

    def __exit__(self, typ: type[BaseException] | None, value: BaseException | None,
                 traceback: TracebackType | None) -> bool:
        if value is None:
            return self._finish()
        try:
            self.gen.throw(value)
        except StopIteration as exc:
            # Suppress StopIteration *unless* it's the same exception that was passed to
            # throw(). This prevents a StopIteration raised inside the "with" statement from
            # being suppressed.
            return exc is not value
        except RuntimeError as exc:
            # Don't re-raise the passed in exception. (issue27122)
            if exc is value:
                exc.with_traceback(traceback)
                return False
            # Avoid suppressing if a StopIteration exception was passed to throw() and later
            # wrapped into a RuntimeError (see PEP 479), but only if the exception wrapped by
            # the RuntimeError is actually StopIteration (see issue29692).
            if isinstance(value, StopIteration) and exc.__cause__ is value:
                value.with_traceback(traceback)
                return False
            raise
        except BaseException as exc:
            # only re-raise if it's *not* the exception that was passed to throw(), because
            # __exit__() must not raise an exception unless __exit__() itself failed. But
            # throw() has to raise the exception to signal propagation, so this fixes the
            # impedance mismatch between the throw() protocol and the __exit__() protocol.
            if exc is not value:
                raise
            exc.with_traceback(traceback)
            return False
        try:
            raise RuntimeError("generator didn't stop after throw()")
        finally:
            self.gen.close()

    def _finish(self) -> bool:
        """__exit__ of a body that raised nothing: the generator must end after its yield."""
        try:
            next(self.gen)
        except StopIteration:
            return False
        try:
            raise RuntimeError("generator didn't stop")
        finally:
            self.gen.close()


class _GeneratorContextManagerNone:
    """What a @contextmanager function annotated Iterator[None] gives (Syntax.Ctxmgr): typeshed's
    _GeneratorContextManager[None], as None as a type argument is not supported yet."""

    def __init__(self, gen: Generator[None, None, None]) -> None:
        self.gen = gen

    def __enter__(self) -> None:
        try:
            next(self.gen)
        except StopIteration:
            raise RuntimeError("generator didn't yield") from None

    def __exit__(self, typ: type[BaseException] | None, value: BaseException | None,
                 traceback: TracebackType | None) -> bool:
        # _GeneratorContextManager.__exit__'s code (a generic function of the generator would
        # need None as a type argument)
        if value is None:
            return self._finish()
        try:
            self.gen.throw(value)
        except StopIteration as exc:
            # Suppress StopIteration *unless* it's the same exception that was passed to
            # throw(). This prevents a StopIteration raised inside the "with" statement from
            # being suppressed.
            return exc is not value
        except RuntimeError as exc:
            # Don't re-raise the passed in exception. (issue27122)
            if exc is value:
                exc.with_traceback(traceback)
                return False
            # Avoid suppressing if a StopIteration exception was passed to throw() and later
            # wrapped into a RuntimeError (see PEP 479), but only if the exception wrapped by
            # the RuntimeError is actually StopIteration (see issue29692).
            if isinstance(value, StopIteration) and exc.__cause__ is value:
                value.with_traceback(traceback)
                return False
            raise
        except BaseException as exc:
            # only re-raise if it's *not* the exception that was passed to throw(), because
            # __exit__() must not raise an exception unless __exit__() itself failed. But
            # throw() has to raise the exception to signal propagation, so this fixes the
            # impedance mismatch between the throw() protocol and the __exit__() protocol.
            if exc is not value:
                raise
            exc.with_traceback(traceback)
            return False
        try:
            raise RuntimeError("generator didn't stop after throw()")
        finally:
            self.gen.close()

    def _finish(self) -> bool:
        """__exit__ of a body that raised nothing: the generator must end after its yield."""
        try:
            next(self.gen)
        except StopIteration:
            return False
        try:
            raise RuntimeError("generator didn't stop")
        finally:
            self.gen.close()


def contextmanager[T](func: Callable[..., Iterator[T]], /) -> Callable[..., _GeneratorContextManager[T]]:
    """@contextmanager decorator.

    Typical usage:

        @contextmanager
        def some_generator(<arguments>):
            <setup>
            try:
                yield <value>
            finally:
                <cleanup>

    This makes this:

        with some_generator(<arguments>) as <variable>:
            <body>

    equivalent to this:

        <setup>
        try:
            <variable> = <value>
            <body>
        finally:
            <cleanup>
    """
    # @contextmanager decorator: the compiler rewrites the function it decorates (above), so
    # this is never compiled. (typeshed keeps the parameters with a ParamSpec, which Snakehead's
    # parser does not take; the rewritten function keeps them.)
    raise NotImplementedError("@contextmanager is rewritten by the compiler")


class _SupportsClose(Protocol):
    """What closing() takes: an object with a close() method."""

    def close(self) -> None: ...


class closing[T: _SupportsClose]:
    """Context to automatically close something at the end of a block.

    Code like this:

        with closing(<module>.open(<arguments>)) as f:
            <block>

    is equivalent to this:

        f = <module>.open(<arguments>)
        try:
            <block>
        finally:
            f.close()
    """
    # Context to automatically close something at the end of a block:
    #
    #     with closing(<module>.open(<arguments>)) as f:
    #         <block>
    #
    # It keeps its argument's type: `as f` gives what was passed.

    def __init__(self, thing: T) -> None:
        self.thing = thing

    def __enter__(self) -> T:
        return self.thing

    def __exit__(self, typ: type[BaseException] | None, value: BaseException | None,
                 traceback: TracebackType | None) -> None:
        self.thing.close()


class nullcontext[T]:
    """Context manager that does no additional processing.

    Used as a stand-in for a normal context manager, when a particular
    block of code is only sometimes used with a normal context manager:

    cm = optional_cm if condition else nullcontext()
    with cm:
        # Perform operation, using optional_cm if condition is True
    """
    # Context manager that does no additional processing: a stand-in for an optional
    # context manager (`cm = optional_cm if condition else nullcontext()`).

    def __init__(self, enter_result: T) -> None:
        self.enter_result = enter_result

    def __enter__(self) -> T:
        return self.enter_result

    def __exit__(self, typ: type[BaseException] | None, value: BaseException | None,
                 traceback: TracebackType | None) -> None:
        pass


class _NullContext:
    """nullcontext() with no argument (Syntax.Ctxmgr): its __enter__ gives None."""

    def __enter__(self) -> None:
        pass

    def __exit__(self, typ: type[BaseException] | None, value: BaseException | None,
                 traceback: TracebackType | None) -> None:
        pass


class suppress:
    """Context manager to suppress specified exceptions

    After the exception is suppressed, execution proceeds with the next
    statement following the with statement.

         with suppress(FileNotFoundError):
             os.remove(somefile)
         # Execution still resumes here if the file was already removed
    """
    # Context manager to suppress the specified exceptions: after one is suppressed,
    # execution proceeds with the next statement after the with statement.
    #
    #     with suppress(FileNotFoundError):
    #         os.remove(somefile)

    def __init__(self, *exceptions: type[BaseException]) -> None:
        self._exceptions = exceptions

    def __enter__(self) -> None:
        pass

    def __exit__(self, exctype: type[BaseException] | None, excinst: BaseException | None,
                 exctb: TracebackType | None) -> bool:
        if exctype is None:
            return False
        for e in self._exceptions:
            if issubclass(exctype, e):
                return True
        if excinst is not None and group_size(excinst) >= 0:
            rest = rest_of(excinst, self._takes)
            if rest is None:
                return True
            raise rest
        return False

    def _takes(self, exc: BaseException) -> bool:
        for e in self._exceptions:
            if issubclass(type(exc), e):
                return True
        return False


class _Redirectable(Protocol):
    """What the standard output may go to: an io.StringIO, an open file, sys.stdout or sys.stderr."""

    def _snk_redirect(self, which: int, on: bool, /) -> None: ...


class redirect_stdout[T: _Redirectable]:
    """Context manager for temporarily redirecting stdout to another file.

        # How to send help() to stderr
        with redirect_stdout(sys.stderr):
            help(dir)

        # How to write help() to a file
        with open('help.txt', 'w') as f:
            with redirect_stdout(f):
                help(pow)
    """

    # (sys.stdout stays the same object, whose text goes there as print()'s does)

    def __init__(self, new_target: T) -> None:
        self._new_target = new_target

    def __enter__(self) -> T:
        self._new_target._snk_redirect(1, True)
        return self._new_target

    def __exit__(self, exctype: type[BaseException] | None, excinst: BaseException | None,
                 exctb: TracebackType | None) -> None:
        self._new_target._snk_redirect(1, False)


class redirect_stderr[T: _Redirectable]:
    """Context manager for temporarily redirecting stderr to another file."""

    def __init__(self, new_target: T) -> None:
        self._new_target = new_target

    def __enter__(self) -> T:
        self._new_target._snk_redirect(2, True)
        return self._new_target

    def __exit__(self, exctype: type[BaseException] | None, excinst: BaseException | None,
                 exctb: TracebackType | None) -> None:
        self._new_target._snk_redirect(2, False)
