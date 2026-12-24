# SPDX-License-Identifier: MIT
"""snakehead.log: a sink is any function of a record; tee(), to(), capture(), and sinks that raise or log."""
import sys
from collections.abc import Callable

from snakehead import log


class Out:
    def __init__(self, name: str) -> None:
        self.name = name

    def write(self, s: str, /) -> int:
        print(self.name, s, end="")
        return len(s)


class Counter:
    def __init__(self) -> None:
        self.n = 0

    def count(self, r: log.Record) -> None:
        self.n += 1
        print("counted", self.n, r.msg)


def shown(r: log.Record) -> None:
    print(r.level, r.logger, r.msg, sorted(r.values), r.file, r.line, r.func, repr(r.span), repr(r.trace_id), repr(r.span_id))
    print(r.time_ns > 1_700_000_000 * 10**9, r.thread != 0)


def kinds() -> None:
    kept: list[log.Record] = []
    c = Counter()
    sinks: list[log.Sink] = [kept.append, lambda r: print("lambda", r.msg), c.count, shown, log.Text(Out("text"), time=False)]
    for s in sinks:
        log.configure(sink=s)
        log.info("one", a=1)
        log.bind(b=2).info("two", a=1)
    print([r.msg for r in kept], c.n)
    # a record kept is data: another sink writes it later
    again = log.Text(Out("again"), time=False)
    for r in kept:
        again(r)


def tees() -> None:
    kept: list[log.Record] = []
    log.configure(sink=log.tee((log.INFO, log.Text(Out("info"), time=False)), (log.ERROR, kept.append),
                               (log.WARNING, log.tee((log.ERROR, log.Text(Out("inner"), time=False))))), level=log.DEBUG)
    log.debug("d")
    log.info("i")
    log.warning("w")
    log.error("e")
    print([r.msg for r in kept])
    log.configure(sink=log.tee())
    log.error("to nothing")
    log.configure(level=log.INFO)


def standard() -> None:
    # built-in sinks of the standard streams, which the runtime writes without a Record
    log.configure(sink=log.Text(sys.stdout, time=False))
    log.info("to stdout", a=1)
    print("between")
    log.warning("again", b="x y")
    log.configure(sink=log.tee((log.INFO, log.Text(sys.stdout, time=False)), (log.ERROR, log.Text(sys.stdout, time=False, color=True))))
    log.info("once")
    log.error("twice")
    kept: list[log.Record] = []
    log.configure(sink=log.tee((log.INFO, log.Text(sys.stdout, time=False)), (log.ERROR, kept.append)))
    log.info("the runtime's alone")
    log.error("both")
    print(len(kept))
    log.Text(sys.stdout, time=False)(kept[0])


def is_masked(r: log.Record, key: str) -> bool:
    v = r.values[key]
    return isinstance(v, str) and v == "***"


def blocks() -> None:
    log.configure(sink=log.Text(Out("process"), time=False))
    with log.to(log.Text(Out("outer"), time=False)):
        log.info("1")
        with log.capture() as cap:
            log.info("2", secret="s")
            log.debug("not wanted")
            with log.to(log.Text(sys.stdout, time=False)):
                log.info("3")
            log.info("4")
        log.info("5")
        print(cap.messages(), is_masked(cap.records[0], "secret"))
    try:
        with log.capture() as cap:
            log.info("6")
            raise KeyError("left")
    except KeyError:
        log.info("7")
    print(cap.messages())


def raising() -> None:
    def bad(r: log.Record) -> None:
        raise ValueError("no room for " + r.msg)

    def logs(r: log.Record) -> None:
        log.error("from a sink")
        print("handled", r.msg)

    log.configure(sink=bad)
    log.info("lost")
    log.info("lost too")
    print("the program goes on")
    log.configure(sink=log.tee((0, bad), (0, lambda r: print("after it", r.msg))))
    log.info("kept")
    log.configure(sink=logs)
    log.info("a")
    log.info("b")


def later(f: Callable[[], None]) -> None:
    f()


def main() -> None:
    kinds()
    tees()
    standard()
    blocks()
    raising()
    later(lambda: log.info("in a lambda"))


if __name__ == "__main__":
    main()
