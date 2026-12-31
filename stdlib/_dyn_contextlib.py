# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: dynamic
"""contextlib for dynamic code: contextmanager, as a function that takes any generator function, redirect_stdout and redirect_stderr
(compiler/ocaml/src/syntax/twins.ml). One whose result is annotated is split by the compiler (Syntax.Ctxmgr).

Adapted from CPython 3.14's Lib/contextlib.py. Copyright (c) 2001 Python Software Foundation; All Rights Reserved.
Used under the PSF License Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: __traceback__ is left as it is.
"""

from collections.abc import Generator
from typing import Any

from _dyn_coroutines import awaited, coroutine
from _dyn_functools import update_wrapper


class GeneratorContextManager:
    """Helper for @contextmanager decorator."""

    def __init__(self, func, args, kwds):
        self.gen = func(*args, **kwds)
        self.func = func
        self.args = args
        self.kwds = kwds

    def __call__(self, func):
        def inner(*args, **kwds):
            with GeneratorContextManager(self.func, self.args, self.kwds):
                return func(*args, **kwds)

        return inner

    def __enter__(self):
        try:
            return next(self.gen)
        except StopIteration:
            raise RuntimeError("generator didn't yield") from None

    def __exit__(self, typ, value, traceback):
        if typ is None:
            try:
                next(self.gen)
            except StopIteration:
                return False
            try:
                raise RuntimeError("generator didn't stop")
            finally:
                self.gen.close()
        try:
            self.gen.throw(value)
        except StopIteration as exc:
            # Suppress StopIteration *unless* it's the same exception that
            # was passed to throw().  This prevents a StopIteration
            # raised inside the "with" statement from being suppressed.
            return exc is not value
        except RuntimeError as exc:
            # Don't re-raise the passed in exception. (issue27122)
            if exc is value:
                return False
            # Avoid suppressing if a StopIteration exception
            # was passed to throw() and later wrapped into a RuntimeError
            # (see PEP 479 for sync generators).
            if isinstance(value, StopIteration) and exc.__cause__ is value:
                return False
            raise
        except BaseException as exc:
            # only re-raise if it's *not* the exception that was
            # passed to throw(), because __exit__() must not raise
            # an exception to signal failure.
            if exc is not value:
                raise
            return False
        try:
            raise RuntimeError("generator didn't stop after throw()")
        finally:
            self.gen.close()


def contextmanager(func):
    """@contextmanager decorator."""

    def helper(*args, **kwds):
        return GeneratorContextManager(func, args, kwds)

    return update_wrapper(helper, func)


class AsyncGeneratorContextManager:
    """Helper for @asynccontextmanager decorator."""

    def __init__(self, func, args, kwds):
        self.gen = func(*args, **kwds)

    def __aenter__(self):
        return coroutine(self._enter(), "_AsyncGeneratorContextManager.__aenter__")

    def _enter(self) -> Generator[Any, Any, Any]:
        try:
            return (yield from awaited(self.gen.__anext__()))
        except StopAsyncIteration:
            raise RuntimeError("generator didn't yield") from None

    def __aexit__(self, typ, value, traceback):
        return coroutine(
            self._exit(typ, value), "_AsyncGeneratorContextManager.__aexit__"
        )

    def _exit(self, typ, value) -> Generator[Any, Any, Any]:
        if typ is None:
            try:
                yield from awaited(self.gen.__anext__())
            except StopAsyncIteration:
                return False
            raise RuntimeError("generator didn't stop")
        if value is None:
            value = typ()
        try:
            yield from awaited(self.gen.athrow(value))
        except StopAsyncIteration as exc:
            return exc is not value
        except RuntimeError as exc:
            if exc is value:
                return False
            if (
                isinstance(value, (StopIteration, StopAsyncIteration))
                and exc.__cause__ is value
            ):
                return False
            raise
        except BaseException as exc:
            if exc is not value:
                raise
            return False
        raise RuntimeError("generator didn't stop after athrow()")


def asynccontextmanager(func):
    """@asynccontextmanager decorator."""

    def helper(*args, **kwds):
        return AsyncGeneratorContextManager(func, args, kwds)

    return update_wrapper(helper, func)


class aclosing:
    """Async context manager for safely finalizing an asynchronously cleaned-up
    resource such as an async generator, calling its ``aclose()`` method.
    """

    def __init__(self, thing):
        self.thing = thing

    def __aenter__(self):
        return coroutine(self._enter(), "aclosing.__aenter__")

    def _enter(self) -> Generator[Any, Any, Any]:
        if False:
            yield
        return self.thing

    def __aexit__(self, *exc_info):
        return coroutine(self._exit(), "aclosing.__aexit__")

    def _exit(self) -> Generator[Any, Any, Any]:
        yield from awaited(self.thing.aclose())


class RedirectStream:
    _snk_which = 1

    def __init__(self, new_target):
        if not hasattr(new_target, "_snk_redirect"):
            raise TypeError(f"the output goes to an io.StringIO or an open file here, not to {type(new_target).__name__!r}")
        self._new_target = new_target

    def __enter__(self):
        self._new_target._snk_redirect(self._snk_which, True)
        return self._new_target

    def __exit__(self, exctype, excinst, exctb):
        self._new_target._snk_redirect(self._snk_which, False)


class redirect_stdout(RedirectStream):
    """Context manager for temporarily redirecting stdout to another file.

        # How to send help() to stderr
        with redirect_stdout(sys.stderr):
            help(dir)

        # How to write help() to a file
        with open('help.txt', 'w') as f:
            with redirect_stdout(f):
                help(pow)
    """


class redirect_stderr(RedirectStream):
    """Context manager for temporarily redirecting stderr to another file."""

    _snk_which = 2
