"""The entries test's host API under CPython: what tasks.pyi describes."""


class Task:
    """A task the host runs."""

    def run(self) -> None:
        pass


def run_unmarked(task: Task) -> None:
    """Runs task.run() with no host entry of its own (not @reenters)."""
    task.run()
