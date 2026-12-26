# SPDX-License-Identifier: MIT
from typing import Protocol


class T:
    def run(self) -> str:
        return "T.run"

    def go(self) -> str:
        return self.run()


class Runs(Protocol):
    def run(self) -> str: ...


def use(t: T) -> str:
    return t.run()
