# SPDX-License-Identifier: MIT
"""snakehead.log at its limits: levels past 64 bits, values nested deeper than a line shows, keys that every
record has, and a __repr__ that ends the program."""
import sys
from typing import Any

from snakehead import log


class Out:
    def write(self, s: str, /) -> int:
        print(s[s.index('"level"'):] if s.startswith("{") else s, end="")
        return len(s)


HUGE = 10**30


def levels() -> None:
    log.configure(level=HUGE)
    log.error("off")
    log.log(HUGE, "as high as the level")
    log.log(HUGE - 1, "all past 64 bits are the same")
    print(log.enabled(HUGE), log.enabled(log.CRITICAL), log.enabled(-HUGE))
    log.configure(level=-HUGE)
    log.log(-HUGE, "as low")
    x = log.logger("app")
    log.configure(level=log.INFO, levels={"app": 2**64 - 100, "low": -(2**64)})
    x.debug("off")
    x.error("off")
    print(x.enabled(log.DEBUG), x.enabled(HUGE), log.logger("low").enabled(-5))
    kept: list[log.Record] = []
    log.configure(levels={}, sink=kept.append)
    log.log(HUGE, "a sink of the program's")
    print(kept[0].level == HUGE)
    log.configure(sink=log.tee((HUGE, kept.append), (-HUGE, log.Json(Out()))))
    log.info("one")
    log.log(HUGE, "both")
    print(len(kept))


def nested(n: int) -> list[Any]:
    x: list[Any] = []
    for _ in range(n):
        x = [x]
    return x


def deep() -> None:
    log.configure(sink=log.Json(Out()), values={"deep": nested(100_000)})
    for n in (1, 62, 63, 64, 65, 100_000):
        log.info("nested", n=n, x=nested(n))
    log.configure(sink=log.Text(Out(), time=False), values={})
    d: dict[str, Any] = {}
    for _ in range(50_000):
        d = {"a": d, "password": 1}
    log.info("a dict", d=d)
    log.bind(x=nested(70)).info("bound")
    seen: list[log.Record] = []
    log.configure(sink=log.pipe(log.tee((0, seen.append), (0, log.Json(Out()))), lambda r: r.with_values(more=nested(64))))
    log.info("piped", x=nested(64))
    print(len(seen), sorted(seen[0].values))
    log.configure(sink=log.Json(Out()))
    e = ValueError("the first")
    for i in range(12):
        e = made(e, i)
    log.error("causes", error=e)


def made(cause: ValueError, i: int) -> ValueError:
    try:
        raise ValueError(str(i)) from cause
    except ValueError as e:
        return e


def own(r: log.Record) -> log.Record | None:
    values: dict[str, Any] = {"msg": 1, "msg_": 2, "time": 3, "a": 4, "msg__": 5}
    return log.Record(r.time_ns, r.level, r.logger, r.msg, values, r.file, 10**25, r.func, r.thread, r.span, r.trace_id, r.span_id)


def keys() -> None:
    try:
        log.configure(level=log.ERROR, values={"a": 1, "msg": 2})
    except ValueError as e:
        print("ValueError:", e)
    log.info("nothing was changed")
    log.configure(sink=log.pipe(log.Json(Out()), own))
    log.info("a line has each key once")


class Leaves:
    def __repr__(self) -> str:
        sys.exit(3)


def leaves() -> None:
    log.configure(sink=log.Json(Out()))
    held: list[Any] = [Leaves(), [Leaves()]]
    for x in held:
        try:
            log.info("x", x=x)
        except SystemExit as e:
            print("left with", e.code)
    log.configure(level=log.DEBUG)
    log.debug("the program goes on")


def main() -> None:
    levels()
    deep()
    keys()
    leaves()


if __name__ == "__main__":
    main()
