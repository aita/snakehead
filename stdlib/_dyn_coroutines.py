# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Coroutines that a program without an event loop drives itself, with send(), throw() and close(), in dynamic code
(compiler/ocaml/src/syntax/coroutines.ml): an `async def` is a generator function, and what a call of it gives is one of these around the generator.
"""

from collections.abc import Generator
from typing import Any


class coroutine:
    def __init__(self, gen, name):
        self._snk_gen = gen
        self._snk_state = 0   # 0 made, 1 begun, 2 at its end
        self.__name__ = name
        self.__qualname__ = name

    def __repr__(self):
        return f"<coroutine object {self.__qualname__} at {id(self):#x}>"

    def __await__(self):
        return coroutine_wrapper(self)

    def __iter__(self):
        raise TypeError("'coroutine' object is not iterable")

    def _snk_go(self):
        if self._snk_state == 2:
            raise RuntimeError("cannot reuse already awaited coroutine")

    def send(self, value):
        self._snk_go()
        if self._snk_state == 0 and value is not None:
            raise TypeError("can't send non-None value to a just-started coroutine")
        self._snk_state = 1
        try:
            return self._snk_gen.send(value)
        except BaseException:
            self._snk_state = 2
            raise

    def throw(self, value):
        self._snk_go()
        self._snk_state = 1
        try:
            return self._snk_gen.throw(value)
        except BaseException:
            self._snk_state = 2
            raise

    def close(self):
        self._snk_state = 2
        self._snk_gen.close()


class coroutine_wrapper:
    """c.__await__(): what `yield from` goes over"""

    def __init__(self, of):
        self._snk_of = of

    def __iter__(self):
        return self

    def __next__(self):
        return self._snk_of.send(None)

    def send(self, value):
        return self._snk_of.send(value)

    def throw(self, value):
        return self._snk_of.throw(value)

    def close(self):
        self._snk_of.close()


def awaited(x):
    """What `await x` goes over: a generator."""
    if type(x) is coroutine:
        if x._snk_state != 0:
            if x._snk_state == 2:
                raise RuntimeError("cannot reuse already awaited coroutine")
            raise RuntimeError("coroutine is being awaited already")
        x._snk_state = 2   # (from here on the one that awaits it has it)
        return x._snk_gen
    if type(x) is async_generator_asend:
        if x._snk_begun:
            raise RuntimeError(f"cannot reuse already awaited {x._snk_name}")
        x._snk_begun = True
        return x._snk_gen
    how = getattr(x, "__await__", None)
    if how is None:
        raise TypeError(f"'{type(x).__name__}' object can't be awaited")
    it = how()
    if not hasattr(it, "__next__"):
        raise TypeError(f"__await__() returned non-iterator of type '{type(it).__name__}'")
    return it


class Item:
    """A value that an async generator yields: what an await in it passes on is no such object"""

    __slots__ = ("value",)

    def __init__(self, value):
        self.value = value


class async_generator:
    def __init__(self, gen, name):
        self._snk_gen = gen
        self._snk_begun = False
        self._snk_closed = False
        self.ag_running = False
        self.__name__ = name
        self.__qualname__ = name

    def __repr__(self):
        return f"<async_generator object {self.__qualname__} at {id(self):#x}>"

    def __aiter__(self):
        return self

    def __anext__(self):
        return async_generator_asend(_step(self, "__anext__", False, None), "__anext__()/asend()")

    def asend(self, value):
        return async_generator_asend(_step(self, "asend", False, value), "__anext__()/asend()")

    def athrow(self, value):
        return async_generator_asend(_step(self, "athrow", True, value), "aclose()/athrow()")

    def aclose(self):
        return async_generator_asend(_close(self), "aclose()/athrow()")


def _step(agen, how, throws, value):
    if agen.ag_running:
        shown = "anext" if how == "__anext__" else how
        raise RuntimeError(f"{shown}(): asynchronous generator is already running")
    if agen._snk_closed:
        raise StopAsyncIteration
    if not agen._snk_begun and not throws and value is not None:
        raise TypeError("can't send non-None value to a just-started async generator")
    agen._snk_begun = True
    agen.ag_running = True
    gen = agen._snk_gen
    ended = False
    try:
        made = gen.throw(value) if throws else gen.send(value)
        while type(made) is not Item:
            try:
                got = yield made
            except BaseException as e:
                made = gen.throw(e)
            else:
                made = gen.send(got)
        return made.value
    except StopIteration:
        ended = True
    except StopAsyncIteration as e:
        agen._snk_closed = True
        raise RuntimeError("async generator raised StopAsyncIteration") from e
    except BaseException:
        agen._snk_closed = True
        raise
    finally:
        agen.ag_running = False
    if ended:
        agen._snk_closed = True
        raise StopAsyncIteration


def _close(agen):
    if agen.ag_running:
        raise RuntimeError("aclose(): asynchronous generator is already running")
    if agen._snk_closed or not agen._snk_begun:
        agen._snk_closed = True
        agen._snk_gen.close()
        return
    agen.ag_running = True
    gen = agen._snk_gen
    try:
        made = gen.throw(GeneratorExit())
        while type(made) is not Item:
            try:
                got = yield made
            except BaseException as e:
                made = gen.throw(e)
            else:
                made = gen.send(got)
    except (StopIteration, GeneratorExit, StopAsyncIteration):
        return
    finally:
        agen._snk_closed = True
        agen.ag_running = False
    raise RuntimeError("async generator ignored GeneratorExit")


class async_generator_asend:
    """What an async generator's methods give, to be awaited"""

    def __init__(self, gen, name):
        self._snk_gen = gen
        self._snk_name = name
        self._snk_begun = False

    def __await__(self):
        return self

    def __iter__(self):
        return self

    def __next__(self):
        return self.send(None)

    def send(self, value):
        self._snk_begun = True
        return self._snk_gen.send(value)

    def throw(self, value):
        self._snk_begun = True
        return self._snk_gen.throw(value)

    def close(self):
        self._snk_gen.close()


def aiter_of(x):
    """What `async for` goes over"""
    if not hasattr(type(x), "__aiter__"):
        raise TypeError(f"'async for' requires an object with __aiter__ method, got {type(x).__name__}")
    it = x.__aiter__()
    if not hasattr(type(it), "__anext__"):
        raise TypeError(
            f"'async for' received an object from __aiter__ that does not implement __anext__: {type(it).__name__}"
        )
    return it


def anext_of(it):
    """What a turn of `async for` over it waits with: a generator"""
    x = it.__anext__()
    if type(x) is coroutine or type(x) is async_generator_asend:
        return awaited(x)
    try:
        return awaited(x)
    except BaseException as e:
        raise TypeError(f"'async for' received an invalid object from __anext__: {type(x).__name__}") from e


def _manager(x, name):
    if not hasattr(type(x), name):
        shown = type(x).__name__
        hint = (
            f" but it supports the context manager protocol. Did you mean to use 'with'?"
            if hasattr(type(x), "__enter__") and hasattr(type(x), "__exit__")
            else ""
        )
        raise TypeError(
            f"'{shown}' object does not support the asynchronous context manager protocol (missed {name} method){hint}"
        )


def aenter(x):
    _manager(x, "__aexit__")
    _manager(x, "__aenter__")
    return x.__aenter__()


def aexit(x, kind, value, tb):
    return x.__aexit__(kind, value, tb)


def aiter(x):
    """aiter(x): the built-in one"""
    if not hasattr(type(x), "__aiter__"):
        raise TypeError(f"'{type(x).__name__}' object is not an async iterable")
    it = x.__aiter__()
    if not hasattr(type(it), "__anext__"):
        raise TypeError(f"aiter() returned not an async iterator of type '{type(it).__name__}'")
    return it


_none = object()


def _next_or(it, default) -> Generator[Any, Any, Any]:
    try:
        return (yield from awaited(it.__anext__()))
    except StopAsyncIteration:
        return default


def anext(it, default=_none):
    """anext(it), anext(it, default): the built-in one"""
    if not hasattr(type(it), "__anext__"):
        raise TypeError(f"'{type(it).__name__}' object is not an async iterator")
    if default is _none:
        return it.__anext__()
    return coroutine(_next_or(it, default), "anext")
