"""Box, whose fields its __init__ makes, defined before the import of crates, whose class
derives from it while this module is still initialising; LIMIT from crates' constant, which
crates has bound by then (its top has run)."""
from typing import Final


class Box:
    def __init__(self, n: int) -> None:
        self.n = n

    def size(self) -> int:
        return self.n


import crates  # noqa: E402  (after Box: crates' top derives from it)

LIMIT: Final = crates.BASE + 1


def make() -> crates.Crate:
    return crates.Crate(LIMIT)
