# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""snakehead.log's methods, whose names the program stores elsewhere: a Logger takes no attribute, so that they are called as they are."""
from snakehead import log


class P:
    def __init__(self, x):
        self.x = x
        self.warning = 1

    def __repr__(self):
        return f"P({self.x})"


def keep(r: log.Record) -> None:
    print(r.level, r.msg, sorted(r.values), r.values)


def main():
    log.configure(sink=keep, values={"v": P(9)})
    x: log.Logger = log.bind(who=P(1))
    x.warning("bound", more={"a": [P(2)]})


main()
