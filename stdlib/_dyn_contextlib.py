# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: dynamic
"""contextlib for dynamic code: contextmanager, as a function that takes any generator function
(compiler/ocaml/src/syntax/twins.ml). One whose result is annotated is split by the compiler (Syntax.Ctxmgr).

Adapted from CPython 3.14's Lib/contextlib.py. Copyright (c) 2001 Python Software Foundation; All Rights Reserved.
Used under the PSF License Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: no functools.wraps; __traceback__ is left as it is.
"""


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

    return helper
