# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: mode=python
"""asynccontextmanager and aclosing of contextlib for dynamic code (compiler/ocaml/src/syntax/twins.ml, second_part): apart from _dyn_contextlib,
as they want the coroutines.

Adapted from CPython 3.14's Lib/contextlib.py. Copyright (c) 2001 Python Software Foundation; All Rights Reserved.
Used under the PSF License Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: coroutines are generators (_dyn_coroutines); __traceback__ is left as it is.
"""

from collections.abc import Generator
from typing import Any

from _dyn_coroutines import awaited, coroutine
from _dyn_functools import update_wrapper


class AsyncGeneratorContextManager:
    """Helper for @asynccontextmanager decorator."""

    def __init__(self, func, args, kwds):
        self.gen = func(*args, **kwds)

    def __aenter__(self):
        return coroutine(self._snk_enter(), "_AsyncGeneratorContextManager.__aenter__")

    def _snk_enter(self) -> Generator[Any, Any, Any]:
        try:
            return (yield from awaited(self.gen.__anext__()))
        except StopAsyncIteration:
            raise RuntimeError("generator didn't yield") from None

    def __aexit__(self, typ, value, traceback):
        return coroutine(
            self._snk_exit(typ, value), "_AsyncGeneratorContextManager.__aexit__"
        )

    def _snk_exit(self, typ, value) -> Generator[Any, Any, Any]:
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
        return coroutine(self._snk_enter(), "aclosing.__aenter__")

    def _snk_enter(self) -> Generator[Any, Any, Any]:
        if False:
            yield
        return self.thing

    def __aexit__(self, *exc_info):
        return coroutine(self._snk_exit(), "aclosing.__aexit__")

    def _snk_exit(self) -> Generator[Any, Any, Any]:
        yield from awaited(self.thing.aclose())
