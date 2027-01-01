from dataclasses import dataclass


@dataclass(frozen=True, slots=True)
class Some[T]:
    v: T
