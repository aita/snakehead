# SPDX-License-Identifier: MIT
# snakehead: dynamic
"""A method without hints that overrides one of a generic class with its arguments given: it takes that one's hints, and the
base's own calls find it."""
import queue


class Base[T]:
    def __init__(self) -> None:
        self.xs: list[T] = []

    def _put(self, item: T) -> None:
        self.xs.append(item)

    def put(self, item: T) -> None:
        self._put(item)


class Middle[T](Base[T]):
    pass


class Numbers(Base[int]):
    def _put(self, item):
        super()._put(item + 1)


class Texts(Middle[str]):
    def _put(self, item):
        super()._put(item + "!")


class Pairs[K, V]:
    def shown(self, key: K, value: V) -> str:
        return "?"

    def text(self, key: K, value: V) -> str:
        return "<" + self.shown(key, value) + ">"


class Own(Pairs[str, int]):
    def shown(self, key, value):
        return key.upper() + str(value + 1)


class Queue(queue.Queue[int]):
    def _put(self, item):
        super()._put(item * 2)


n = Numbers()
n.put(1)
t = Texts()
t.put("a")
print(n.xs, t.xs, Own().text("k", 1))
q = Queue()
q.put(4)
print(q.get())
