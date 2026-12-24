from abc import ABC, abstractmethod
from collections.abc import Callable, Iterator


class Repo[K, V](ABC):
    def __init__(self) -> None:
        self.d: dict[K, V] = {}

    @abstractmethod
    def key(self, v: V) -> K: ...
    def put(self, v: V) -> K:
        k = self.key(v)
        self.d[k] = v
        return k

    def find(self, k: K, d: V) -> V:
        return self.d.get(k, d)

    def items(self) -> Iterator[tuple[K, V]]:
        for k, v in self.d.items():
            yield k, v

    def pick(self, f: Callable[[V], bool]) -> list[V]:
        return [v for v in self.d.values() if f(v)]


def group[T, G](xs: list[T], f: Callable[[T], G]) -> dict[G, list[T]]:
    out: dict[G, list[T]] = {}
    for x in xs:
        out.setdefault(f(x), []).append(x)
    return out
