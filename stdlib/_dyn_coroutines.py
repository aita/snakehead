# SPDX-License-Identifier: MIT
# snakehead: dynamic
"""Coroutines that a program without an event loop drives itself, with send(), throw() and close(), in dynamic code
(compiler/ocaml/src/syntax/coroutines.ml): an `async def` is a generator function, and what a call of it gives is one of these around the generator.
"""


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
    how = getattr(x, "__await__", None)
    if how is None:
        raise TypeError(f"'{type(x).__name__}' object can't be awaited")
    it = how()
    if not hasattr(it, "__next__"):
        raise TypeError(f"__await__() returned non-iterator of type '{type(it).__name__}'")
    return it
