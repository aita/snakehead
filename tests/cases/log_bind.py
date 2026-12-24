# SPDX-License-Identifier: MIT
"""snakehead.log: loggers with values of their own, the order of equal keys, and what a call says of its place."""
from collections.abc import Callable, Iterator

from snakehead import log


class Out:
    def write(self, s: str, /) -> int:
        print("{" + s[s.index(",") + 1:], end="")
        return len(s)


class Server:
    def __init__(self, name: str) -> None:
        self.log = log.bind(server=name)

    def serve(self, n: int) -> None:
        self.log.info("serving", n=n)
        self.log.bind(n=n).debug("not wanted")


def order() -> None:
    a = log.bind(x=1, y=2)
    b = a.bind(y=3, z=4)
    print(a.name, b.name)
    a.info("a")
    b.info("b")
    b.info("the call's own first", z=5, x=6, w=7)
    log.logger("app.db", pool=3).warning("another name", pool=4)
    log.logger("a b\n").error("an odd name")


def calls(n: int) -> int:
    print("called", n)
    return n


def evaluated() -> None:
    # the arguments are evaluated whether or not the record is wanted, in their order
    log.debug("off", a=calls(1), b=calls(2))
    log.info("on", a=calls(3), b=calls(4))
    log.logger("quiet").info("off too", a=calls(5))
    log.log(calls(20), "a level", a=calls(6))
    log.log(calls(5), "a level below", a=calls(7))
    log.log(log.WARNING + 5, "between two")
    log.log(60, "above all")


def numbers(n: int) -> Iterator[int]:
    for i in range(n):
        log.info("in a generator", i=i)
        yield i


def places() -> None:
    def inner() -> None:
        log.info("nested")

    inner()
    f: Callable[[str], None] = lambda m: log.info(m, by="a lambda")
    f("passed")
    print(sum(numbers(2)))
    print([calls(i) for i in range(2)])
    (log
        .info("over", a=1,
              b=2))


def tested() -> None:
    print(log.enabled(log.DEBUG), log.enabled(log.INFO), log.enabled(25))
    q = log.logger("quiet")
    print(q.enabled(log.INFO), q.enabled(log.ERROR), log.logger("quiet.er").enabled(30), log.logger("quieter").enabled(20))
    if log.enabled(log.INFO):
        log.info("guarded")


def main() -> None:
    log.configure(sink=log.Json(Out()), levels={"quiet": log.ERROR}, values={"service": "shop", "x": 0})
    Server("one").serve(1)
    order()
    evaluated()
    places()
    tested()


if __name__ == "__main__":
    main()
    log.info("at the module's top")
