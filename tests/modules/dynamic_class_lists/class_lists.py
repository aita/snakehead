# SPDX-License-Identifier: MIT
class A:
    def __init__(self, n: int) -> None: self.n = n
class B(A): pass
KINDS: list[type[A]] = [A, B]
TABLE: dict[str, type[A]] = {"a": A}
PAIRS: list[tuple[type[A], int]] = [(A, 1)]
def kinds() -> list[type[A]]: return [B]
