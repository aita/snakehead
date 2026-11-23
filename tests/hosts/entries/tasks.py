"""The entries test's host API under CPython: what tasks.pyi describes."""


class Task:
    """A task the host runs."""

    def run(self) -> None:
        pass


def run_unmarked(task: Task) -> None:
    """Runs task.run() with no host entry of its own (not @reenters)."""
    task.run()


def fresh_task() -> Task:
    """A new task (allocates)."""
    return Task()


def sneaky_task() -> Task:
    """A new task, which the stub does not mark @allocates."""
    return Task()
