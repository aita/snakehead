# SPDX-License-Identifier: MIT AND PSF-2.0
# mypy: disable-error-code="empty-body"
"""time: the clocks and sleep(), the runtime's (declared here with @cpp).

perf_counter() and monotonic() read one monotonic clock (C++'s steady_clock), as CPython's do
on Linux; time() reads the system clock. The *_ns functions give nanoseconds as an int.
sleep() blocks the thread (only where the platform allows blocking: a desktop program);
it raises CPython's ValueError for a negative or nan length. Not yet: the calendar functions
(localtime, strftime, struct_time) and the other clocks (process_time, thread_time).

The functions' docstrings are CPython 3.14's Modules/timemodule.c.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: none.
"""

from snakehead.pragma import cpp

__all__ = ["monotonic", "monotonic_ns", "perf_counter", "perf_counter_ns", "sleep", "time", "time_ns"]


@cpp("snakehead::time::perf_counter", raises=False, allocates=None)
def perf_counter() -> float:
    """perf_counter() -> float

    Performance counter for benchmarking.
    """
    ...


@cpp("snakehead::time::perf_counter_ns", raises=False, allocates=None)
def perf_counter_ns() -> int:
    """perf_counter_ns() -> int

    Performance counter for benchmarking as nanoseconds.
    """
    ...


@cpp("snakehead::time::perf_counter", raises=False, allocates=None)
def monotonic() -> float:
    """monotonic() -> float

    Monotonic clock, cannot go backward.
    """
    ...


@cpp("snakehead::time::perf_counter_ns", raises=False, allocates=None)
def monotonic_ns() -> int:
    """monotonic_ns() -> int

    Monotonic clock, cannot go backward, as nanoseconds.
    """
    ...


@cpp("snakehead::time::time", raises=False, allocates=None)
def time() -> float:
    """time() -> floating-point number

    Return the current time in seconds since the Epoch.
    Fractions of a second may be present if the system clock provides them.
    """
    ...


@cpp("snakehead::time::time_ns", raises=False, allocates=None)
def time_ns() -> int:
    """time_ns() -> int

    Return the current time in nanoseconds since the Epoch.
    """
    ...


@cpp("snakehead::time::sleep", allocates=None, waits=True)
def sleep(secs: int | float, /) -> None:
    """sleep(seconds)

    Delay execution for a given number of seconds.  The argument may be
    a floating-point number for subsecond precision.
    """
    ...
