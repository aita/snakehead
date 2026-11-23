"""Host entries: nothing of a faulted script call is left behind for later script code.

The driver (entries_run.cpp; run.py under CPython) runs each task's run() and then
raise_boom() under host entries of their own, then calls after(). Faulty faults in a finally
while a Boom of its own is pending, and raise_boom leaves a Boom uncaught at its entry;
neither may still be pending when after() runs.
"""
from tasks import Task, fresh_task


class Boom(Exception):
    pass


def _boom_then_fault(xs: list[int]) -> None:
    try:
        raise Boom()
    finally:
        print("cleanup", xs[3])


class Faulty(Task):
    def run(self) -> None:
        try:
            _boom_then_fault([1, 2])
        except Boom:
            print("caught in run")


class Quiet(Task):
    def run(self) -> None:
        print("quiet ran")


def _may_raise(fail: bool) -> int:
    if fail:
        raise Boom()
    return 7


def tasks() -> list[Task]:
    return [Faulty(), Quiet(), fresh_task()]


def raise_boom() -> None:
    """Run by the driver under a host entry: a user exception that reaches it. (An override
    of Task.run may not raise: the host calls it from C++ and could not see it.)"""
    _may_raise(True)


def after() -> None:
    try:
        print("returned", _may_raise(False))
    except Boom:
        print("a stale Boom was caught")
