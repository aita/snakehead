# SPDX-License-Identifier: MIT
# Function values made in a comprehension beside others: what a call of one may raise, in one order.
from __future__ import annotations

from collections.abc import Callable


def index(xs: list[int], n: int) -> int:
    return xs[n]


def parse(text: str) -> int:
    return int(text)


class Task:
    def __init__(self, work: Callable[[], int]) -> None:
        self.work = work

    def run(self) -> int:
        return self.work()


def result(task: Task) -> str:
    try:
        return str(task.run())
    except LookupError:
        return "no item"
    except ValueError:
        return "no number"


def main() -> None:
    xs = [4, 5]
    tasks = [Task(lambda: index(xs, 2))]
    tasks += [Task(lambda: index(xs, 1)) for _ in range(2)] + [Task(lambda: parse("6")), Task(lambda: parse("x"))]
    print([result(t) for t in tasks])


main()
