"""The entries test's host API under CPython: what tasks.pyi describes."""


class Task:
    """A task the host runs."""

    def run(self) -> None:
        pass
