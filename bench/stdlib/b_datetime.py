# SPDX-License-Identifier: MIT
from datetime import date, datetime, timedelta, timezone

from harness import run


def new_datetime(n: int) -> int:
    t = 0
    for i in range(n):
        t += datetime(2024, i % 12 + 1, i % 28 + 1, i % 24, i % 60, 7, i % 1000).microsecond
    return t


def add_timedelta(n: int) -> int:
    d = datetime(2024, 1, 1)
    step = timedelta(hours=7, seconds=13)
    for _ in range(n):
        d = d + step
    return d.day


def subtract(n: int) -> int:
    a = datetime(2024, 5, 17, 12, 30)
    b = datetime(2020, 1, 2, 3, 4, 5)
    t = 0
    for _ in range(n):
        t += (a - b).days
    return t


def compare(n: int) -> int:
    ds = [datetime(2024, 1, 1 + i % 28, i % 24) for i in range(100)]
    t = 0
    for i in range(n):
        if ds[i % 100] < ds[(i + 1) % 100]:
            t += 1
    return t


def isoformat(n: int) -> int:
    d = datetime(2024, 5, 17, 12, 30, 5, 123456)
    t = 0
    for _ in range(n):
        t += len(d.isoformat())
    return t


def fromisoformat(n: int) -> int:
    t = 0
    for _ in range(n):
        t += datetime.fromisoformat("2024-05-17T12:30:05.123456").minute
    return t


def strftime(n: int) -> int:
    d = datetime(2024, 5, 17, 12, 30, 5, 123456)
    t = 0
    for _ in range(n):
        t += len(d.strftime("%Y-%m-%d %H:%M:%S"))
    return t


def weekday(n: int) -> int:
    d = date(2024, 5, 17)
    one = timedelta(days=1)
    t = 0
    for i in range(n):
        t += d.weekday()
        d = d + one if i % 1000 else date(2024, 5, 17)
    return t


def timestamp_utc(n: int) -> int:
    t = 0
    for i in range(n):
        d = datetime.fromtimestamp(1700000000 + i, timezone.utc)
        t += int(d.timestamp()) % 7
    return t


def timedelta_ops(n: int) -> int:
    a = timedelta(days=1, seconds=5)
    t = 0
    for i in range(n):
        t += int((a * (i % 9) + timedelta(minutes=i % 100)).total_seconds())
    return t


def replace_hash(n: int) -> int:
    d = datetime(2024, 5, 17)
    seen: dict[date, int] = {}
    b = d.date()
    for i in range(n):
        k = b.replace(day=i % 28 + 1)
        seen[k] = seen.get(k, 0) + 1
    return len(seen)


run("datetime.new", new_datetime)
run("datetime.add", add_timedelta)
run("datetime.sub", subtract)
run("datetime.lt", compare)
run("datetime.isoformat", isoformat)
run("datetime.fromisoformat", fromisoformat)
run("datetime.strftime", strftime)
run("date.weekday+add", weekday)
run("datetime.timestamp", timestamp_utc)
run("timedelta.ops", timedelta_ops)
run("date.replace+hash", replace_hash)
