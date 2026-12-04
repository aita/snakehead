from dataclasses import dataclass


@dataclass(frozen=True)
class R:
    n: int


def name(r: R) -> str:
    return f"m1:{r.n}"
