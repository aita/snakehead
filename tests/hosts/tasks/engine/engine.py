"""The engine's Python package as far as the tasks test needs it, without the engine: the tasks'
exceptions, which are the engine's (`from engine import TaskFailed`). run.py and mypy_test.py
put this directory on the path; the compiled program gets them from the runtime."""


class TaskFailed(Exception):
    """What a waiter gets at its suspension when the task it waits on faulted."""


class TaskCancelled(Exception):
    """What a cancelled task gets where it waits, and what its waiters get."""
