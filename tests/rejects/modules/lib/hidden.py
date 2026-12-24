"""A module the rejects in tests/rejects/modules import: a public function gives an object of
its private class."""


class _Hidden:
    def __init__(self) -> None:
        self.n = 1


def make() -> _Hidden:
    return _Hidden()
_count = 3
