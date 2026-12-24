# SPDX-License-Identifier: MIT
"""The driver of the host's log test under CPython (journal_run.cpp is the compiled one): the host's log is a sink
given to configure(), and its levels configure()'s."""
from snakehead import log

import journal

taken = 0


def to_log(r: log.Record) -> None:
    global taken
    taken += 1
    line: list[str] = []
    log.Json(Lines(line))(r)
    print("host:", r.level, r.logger + "".join([" " + k for k in r.values]), "|", line[0][line[0].index(",") + 1:], end="")


def to_c_log(r: log.Record) -> None:
    line: list[str] = []
    log.Text(Lines(line), time=False)(r)
    print("C host:", r.level, r.msg, "|", line[0], end="")


class Lines:
    def __init__(self, lines: list[str]) -> None:
        self.lines = lines

    def write(self, s: str, /) -> int:
        self.lines.append(s)
        return len(s)


def own(level: int, msg: str) -> None:
    """A record of the host's own, which has no place in a file."""
    def placeless(r: log.Record) -> log.Record:
        return log.Record(r.time_ns, r.level, r.logger, r.msg, r.values, "", 0, "", r.thread, "", "", "")

    with log.to(log.pipe(current, placeless)):
        log.logger("engine").log(level, msg, frame=7, token="a b", secret=True)


current: log.Sink = to_log


def take(sink: log.Sink) -> None:
    global current
    current = sink
    log.configure(sink=sink)


def main() -> None:
    take(to_log)
    journal.work(1)
    own(log.INFO, "the host's")
    own(log.DEBUG, "off")
    log.configure(levels={"journal.db": log.DEBUG})
    journal.work(2)
    log.configure(level=log.DEBUG, levels={"journal.db": log.ERROR})
    journal.work(3)
    journal.mine(True)
    journal.work(4)
    global current
    current = log.pipe(lambda r: print("the program's:", r.logger, r.level, r.msg, sorted(r.values)), journal.kept)
    own(log.ERROR, "to the program's")
    own(log.ERROR, "dropped")
    take(to_c_log)
    log.configure(level=log.INFO, levels={"journal": log.ERROR, "journal.db": log.DEBUG})
    journal.work(5)
    own(log.WARNING, "through C")
    print(taken, "taken")


if __name__ == "__main__":
    main()
