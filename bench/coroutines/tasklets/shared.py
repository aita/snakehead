"""A state machine (a generator, as an `async def` is) and tasklets on one scheduler; and Luau's R2 and R7."""
from collections.abc import Callable, Generator

from tasklets import channel, run, schedule, tasklet


def machine(a: "channel[int]", b: "channel[int]") -> "Generator[channel[int], int, int]":
    """It stops in its own body only, and gives what it waits for."""
    x = yield a
    y = yield b
    return x * y


def drive(g: "Generator[channel[int], int, int]") -> int:
    """What a loop's Task does, in a tasklet: the machine's waits block the tasklet alone."""
    got = 0
    try:
        ch = next(g)
        while True:
            ch = g.send(ch.receive())
    except StopIteration as e:
        v = e.value
        if isinstance(v, int):
            got = v
    return got


a: channel[int] = channel()
b: channel[int] = channel()


def waits() -> None:
    print("the machine gave", drive(machine(a, b)))


def sends() -> None:
    a.send(6)
    schedule()
    b.send(7)


tasklet(waits)()
tasklet(sends)()
run()


# R7: functions out of a table, whose callee nobody knows; R2: stopped within a try, which gets the error raised after
def stops(v: int) -> int:
    schedule()
    return v + 1


def fails(v: int) -> int:
    schedule()
    raise ValueError(str(v))


table: dict[str, Callable[[int], int]] = {"stops": stops, "fails": fails}


def protected() -> None:
    for name in ("stops", "fails", "stops"):
        try:
            print(name, table[name](1))
        except ValueError as e:
            schedule()
            print("caught", e)


tasklet(protected)()
tasklet(protected)()
run()
