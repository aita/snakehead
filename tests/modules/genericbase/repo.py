"""A generic base class with an abstract method, a generator method and a dataclass."""
from abc import ABC, abstractmethod
from collections.abc import Iterator
from dataclasses import dataclass


class Repo[K, V](ABC):
    title = "repo"

    def __init__(self) -> None:
        self.rows: dict[K, V] = {}

    @abstractmethod
    def key(self, value: V) -> K: ...

    def add(self, value: V) -> K:
        k = self.key(value)
        self.rows[k] = value
        return k

    def find(self, k: K) -> V | None:
        return self.rows[k] if k in self.rows else None

    def each(self) -> Iterator[V]:
        for k in self.rows:
            yield self.rows[k]

    def about(self) -> str:
        return f"{self.title} {len(self.rows)}"


@dataclass
class Event[T]:
    payload: T
    at: int = 0

    def described(self) -> str:
        return f"{self.at}:{len([self.payload])}"
