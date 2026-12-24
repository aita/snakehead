# SPDX-License-Identifier: MIT
"""heapq's min-heap and bisect over objects ordered by their class's __lt__, or by
@dataclass(order=True)."""

import heapq
from bisect import bisect, bisect_left, bisect_right, insort, insort_left
from dataclasses import dataclass


class Job:
    def __init__(self, at: int, name: str) -> None:
        self.at = at
        self.name = name

    def __repr__(self) -> str:
        return f"{self.name}@{self.at}"

    def __lt__(self, other: "Job") -> bool:
        if self.at < 0:
            raise ValueError("no time")
        return self.at < other.at


@dataclass(order=True)
class Task:
    priority: int
    name: str


class Queue:
    def __init__(self) -> None:
        self.heap: list[Job] = []

    def push(self, job: Job) -> None:
        heapq.heappush(self.heap, job)

    def pop(self) -> Job:
        return heapq.heappop(self.heap)


q = Queue()
for i in range(12):
    q.push(Job(i * 7 % 5, chr(97 + i)))
print(q.heap)
print([q.pop() for _ in range(12)])
jobs = [Job(i * 37 % 11, str(i)) for i in range(20)]
heapq.heapify(jobs)
print(jobs)
print(
    heapq.heapreplace(jobs, Job(4, "r")),
    heapq.heappushpop(jobs, Job(0, "p")),
    heapq.heappushpop(jobs, Job(-0, "z")),
)
print(jobs[0], len(jobs))
try:
    heapq.heappush(jobs, Job(-1, "bad"))
except ValueError as e:
    print(e, len(jobs))
xs = sorted([Job(n, "x") for n in [1, 3, 3, 5]])
j = Job(3, "new")
print(
    bisect(xs, j),
    bisect_left(xs, j),
    bisect_right(xs, j, 0, 2),
    bisect_left(xs, j, lo=2),
)
insort(xs, j)
insort_left(xs, Job(3, "first"))
print(xs)
tasks: list[Task] = []
for t in [Task(3, "c"), Task(1, "b"), Task(1, "a")]:
    heapq.heappush(tasks, t)
while tasks:
    print(heapq.heappop(tasks))
