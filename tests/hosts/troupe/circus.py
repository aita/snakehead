"""The CPython twin of the troupe test's host API (circus.hpp, circus.pyi)."""


class Act:
    def __init__(self, at: float = 0.0) -> None:
        self.at = at

    def update(self, dt: float) -> None:
        pass

    def on_end(self) -> None:
        pass


def encore(n: int) -> None:
    import troupe
    troupe.echo(n)
