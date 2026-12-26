# SPDX-License-Identifier: MIT
# Hints in quotes, and Optional: a hint says the same with the quotes as without them, so what comes out of a
# function that has one is followed as it is.
# holds: main got = Job,NoneType
# holds: main back = Job,NoneType
# holds: main kept = Job,NoneType
# holds: main count = int
# holds: Job link = Job,NoneType
from typing import Optional


class Job:
    def __init__(self, ident, link: 'Job | None'):
        self.ident = ident
        self.link = link

    def after(self) -> 'Job | None':
        return self.link

    def last(self) -> "Optional[Job]":
        at = self
        while at.link is not None:
            at = at.link
        return at if at is not self else None


def pick(job: 'Job', far: bool) -> Optional['Job']:
    if far:
        return job.last()
    return job.after()


def length(job: 'Job') -> 'int':
    n = 0
    at = job
    while at is not None:
        n += 1
        at = at.after()
    return n


def main():
    head = Job(0, None)
    for i in range(1, 5):
        head = Job(i, head)
    got = head.after()
    back = head.last()
    kept = pick(head, True)
    count = length(head)
    print(got.ident if got is not None else None, back.ident if back is not None else None)
    print(kept.ident if kept is not None else None, count)
    alone = Job(9, None)
    print(alone.after(), alone.last(), pick(alone, False), length(alone))


main()
