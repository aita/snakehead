# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""snakehead.log in dynamic code: the values are what they are when the program runs. A dict's secrets are masked
there too, a set or a key that is no str is CPython's TypeError, and a Logger needs its type written."""
from snakehead import log


class P:
    def __init__(self, x):
        self.x = x

    def __repr__(self):
        return f"P({self.x})"


class Out:
    def write(self, s: str, /) -> int:
        print(s[s.index('"level"'):], end="")
        return len(s)


def keep(r: log.Record) -> None:
    print(r.level, r.logger, r.msg, sorted(r.values), r.line)


def work(a, b):
    log.info("work", a=a, b=b, c=[a, (b, None)], d={"k": a, "password": b, "in": [{"secret": a}]})
    try:
        return a / b
    except ZeroDivisionError as e:
        log.error("failed", error=e)


def main():
    log.configure(sink=log.Json(Out()))
    work(1, 0)
    work(4, 2.5)
    for v in ({1: 2}, {1, 2}, frozenset([1]), {"a": {None: 1}}, [{(1, 2): 3}]):
        try:
            log.info("x", v=v)
        except TypeError as e:
            print("TypeError:", e)
    d = {"n": 1}
    d["self"] = [d]
    log.info("a cycle", d=d)
    f = None
    for _ in range(200):
        f = {"f": f}
    log.info("deep", f=f)
    x: log.Logger = log.bind(who=P(1))
    x.warning("bound", more={"a": [P(2)]})
    log.configure(sink=keep, values={"v": P(9)})
    x.info("kept", n=1)
    x.debug("off")


main()
