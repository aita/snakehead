# SPDX-License-Identifier: MIT
"""A program whose host takes its log (docs/hosts.md, "A host's log"): the driver is journal_run.cpp, its
CPython twin run.py. Without a sink of its own its records reach the host's; with one, they reach that, and
so do the host's own."""
from snakehead import log


def work(n: int) -> None:
    log.info("working", n=n, password="p")
    log.debug("only where the host asks")
    log.logger("journal.db").debug("a level by prefix", rows=[1, 2])


def mine(on: bool) -> None:
    log.configure(sink=log.pipe(lambda r: print("the program's:", r.logger, r.level, r.msg, sorted(r.values)), kept) if on else log.stderr())


def kept(r: log.Record) -> log.Record | None:
    return None if r.msg == "dropped" else r
