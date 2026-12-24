"""Objects that refer to a traceback alone: it lives as long as they do."""

import traceback
from types import TracebackType


class Report:
    def __init__(self, tb: TracebackType, at: float) -> None:
        self.tb = tb
        self.at = at


class Late(Report):
    def __init__(self, tb: TracebackType, at: float, urgent: bool) -> None:
        super().__init__(tb, at)
        self.urgent = urgent


def fail(n: int) -> None:
    raise ValueError(f"number {n}")


def report(n: int) -> Report:
    try:
        fail(n)
    except ValueError as e:
        tb = e.__traceback__
        assert tb is not None
        return Report(tb, n / 2) if n % 2 == 0 else Late(tb, n / 2, n % 3 == 0)
    raise AssertionError


def churn(n: int) -> int:
    kept: list[list[int]] = []
    for i in range(n):
        kept.append([i, i + 1])
        if len(kept) > 100:
            kept.clear()
    return len(kept)


def names(tb: TracebackType) -> list[str]:
    return [frame.name for frame in traceback.extract_tb(tb)]


def main() -> None:
    reports = [report(i) for i in range(50)]
    print(churn(200000))
    for r in reports:
        r.tb = reports[(int(r.at * 2) + 1) % 50].tb
    print(churn(200000))
    print(sum((r.at for r in reports), 0.0), sorted({" ".join(names(r.tb)) for r in reports}))


main()
