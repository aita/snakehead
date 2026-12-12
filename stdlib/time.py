# SPDX-License-Identifier: MIT
# mypy: disable-error-code="empty-body"
"""time: the clocks and sleep(), the runtime's (declared here with @cpp).

perf_counter() and monotonic() read one monotonic clock (C++'s steady_clock), as CPython's do
on Linux; time() reads the system clock. The *_ns functions give nanoseconds as an int.
sleep() blocks the thread (only where the platform allows blocking: a desktop program);
it raises CPython's ValueError for a negative or nan length. Not yet: the calendar functions
(localtime, strftime, struct_time) and the other clocks (process_time, thread_time).
"""

from snakehead import cpp

__all__ = ["monotonic", "monotonic_ns", "perf_counter", "perf_counter_ns", "sleep", "time", "time_ns"]


@cpp("snakehead::time::perf_counter", raises=False)
def perf_counter() -> float:
    """The monotonic clock, in seconds: for measuring intervals."""
    ...


@cpp("snakehead::time::perf_counter_ns", raises=False)
def perf_counter_ns() -> int:
    """perf_counter() in nanoseconds."""
    ...


@cpp("snakehead::time::perf_counter", raises=False)
def monotonic() -> float:
    """The monotonic clock, in seconds (perf_counter's)."""
    ...


@cpp("snakehead::time::perf_counter_ns", raises=False)
def monotonic_ns() -> int:
    """monotonic() in nanoseconds."""
    ...


@cpp("snakehead::time::time", raises=False)
def time() -> float:
    """The system clock: seconds since the epoch."""
    ...


@cpp("snakehead::time::time_ns", raises=False)
def time_ns() -> int:
    """time() in nanoseconds."""
    ...


@cpp("snakehead::time::sleep")
def sleep(secs: int | float, /) -> None:
    """Block for secs seconds."""
    ...
