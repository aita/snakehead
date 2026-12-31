"""Tasklets that are blocked and dropped, and the collector."""
import gc
from collections.abc import Callable

from tasklets import channel, run, tasklet


def waits(ch: "channel[int]") -> Callable[[], None]:
    def f() -> None:
        xs = [ch.receive()]
        print(xs)
    return f


def one_round() -> None:
    for i in range(1000):
        ch: channel[int] = channel()
        tasklet(waits(ch))()
    run()


for k in range(100):
    one_round()
    gc.collect()
print("100,000 dropped while they waited")
