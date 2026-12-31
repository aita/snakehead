# SPDX-License-Identifier: MIT
"""Sums and differences of datetimes over the whole range, timedelta() of ints, and fromisoformat() of plain texts."""

import random
from datetime import date, datetime, timedelta, timezone


def show(s: str) -> None:
    try:
        print(repr(s), repr(datetime.fromisoformat(s)))
    except ValueError as e:
        print(repr(s), e)


def main() -> None:
    r = random.Random(5)
    lo = datetime(1, 1, 1)
    hi = datetime(9999, 12, 31, 23, 59, 59, 999999)
    span = 86400 * 3652058
    h = 0
    for i in range(4000):
        a = lo + timedelta(seconds=r.randrange(span), microseconds=r.randrange(1000000))
        k = r.randrange(4)
        d = timedelta(
            days=r.randrange(-40, 40) if k else r.randrange(-3000000, 3000000),
            seconds=r.randrange(-90000, 90000),
            microseconds=r.randrange(-400000, 400000),
        )
        try:
            b = a + d
            c = a - d
        except OverflowError as e:
            h += len(str(e)) + i
            continue
        if b - a != d or a - c != d or (b - a).days != d.days:
            print("bad", a, d)
        h = (
            (h * 31 + b.toordinal() + b.microsecond + c.second + (b - c).seconds)
            % 1000000007
        )
        if i % 500 == 0:
            print(a, d, b, c, b - c, a - hi)
    print(h)
    for t in (
        timedelta(5, -1, -1),
        timedelta(-1, 86399, 1000000),
        timedelta(weeks=-3, hours=50, minutes=-61, milliseconds=1001),
        timedelta(microseconds=-(10**15)),
        timedelta(True),
        timedelta(999999999, 86399, 999999),
    ):
        print(repr(t), t)
    for n in (10**9, -(10**9), 2**31, 10**30):
        try:
            print(timedelta(n), timedelta(0, n))
        except OverflowError as e:
            print(e)
    for q in (timedelta(days=1), timedelta(microseconds=1)):
        for at, g in ((hi, 1), (lo, -1)):
            try:
                print(at + (q if g > 0 else -q))
            except OverflowError as w:
                print(w)
    for s in (
        "2024-05-17T12:30:05",
        "2024-05-17 12:30:05.123456",
        "2024-05-17T12:30:05.123",
        "2024-05-17T12:30:05,123",
        "2024-05-17T24:00:00",
        "2024-12-31T24:00:00.000",
        "2024-05-17T24:00:01",
        "2024-02-30T12:30:05",
        "2024-13-17T12:30:05",
        "0000-05-17T12:30:05",
        "2024-05-17T12:60:05",
        "2024-05-17T12:30:60",
        "2024-05-17T25:30:05",
        "2024-05-17T12:30:0a",
        "2024-05-17T12:30:05.12345a",
        "2024-05-17T12:30:05Z",
        "2024-05-17T12:30:05+0100",
        "2024-05-17T12:30+01:00",
        "2024-05-17é12:30:05",
        "2024-05-17T12-30:05",
        "2024-05-17T12:30:05x123",
        "２024-05-17T12:30:05",
        "2024-W20-5T12:30:05.000",
        "20240517T123005.123",
        "2024-05-17T12:30:05.+23",
    ):
        show(s)
    u = datetime(2024, 1, 1, tzinfo=timezone.utc)
    print(
        u + timedelta(hours=30),
        u - datetime(2023, 3, 1, 5, tzinfo=timezone(timedelta(hours=2))),
        date(2024, 3, 1) - date(2023, 3, 1),
    )


main()
