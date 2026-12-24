# datetime: dates, times, timedeltas and time zones, against CPython's C module. Nothing here
# depends on the machine's time zone or clock (they are only compared with themselves).
from datetime import (MAXYEAR, MINYEAR, UTC, date, datetime, time, timedelta, timezone,
                      tzinfo)


class Fixed(tzinfo):
    def __init__(self, minutes: int, name: str) -> None:
        self._offset = timedelta(minutes=minutes)
        self._label = name

    def utcoffset(self, dt: datetime | None, /) -> timedelta | None:
        return self._offset

    def tzname(self, dt: datetime | None, /) -> str | None:
        return self._label

    def dst(self, dt: datetime | None, /) -> timedelta | None:
        return timedelta(0)

    def __repr__(self) -> str:
        return f"Fixed({self._label!r})"


class Holiday(date):
    pass


def deltas() -> None:
    values = [
        timedelta(), timedelta(1), timedelta(-1), timedelta(days=1, seconds=1, microseconds=1),
        timedelta(hours=25, minutes=61, seconds=-5), timedelta(weeks=2, milliseconds=1500),
        timedelta(0.5, 0.25, 0.125), timedelta(microseconds=2.5), timedelta(microseconds=3.5),
        timedelta(seconds=-1e-7), timedelta(days=1e-6, hours=-0.1), timedelta(microseconds=315537897599999999),
    ]
    for d in values:
        print(repr(d), d, d.days, d.seconds, d.microseconds, d.total_seconds(), bool(d), repr(-d))
    a, b = timedelta(days=3, seconds=7), timedelta(hours=-5, microseconds=3)
    print(a + b, a - b, a * 3, a * -2, a * 0.5, b * 1.25, a // 7, b // -3, a / b, a % b)
    print(a == b, a != b, a < b, a <= b, a > b, a >= b, a == timedelta(3, 7))
    print(hash(a) == hash(timedelta(3, 7)), {a: "a"}[timedelta(3, 7)])
    print(timedelta.min, timedelta.max, timedelta.resolution)
    print(min(values, key=lambda d: d.total_seconds()), sorted(values, key=lambda d: d.total_seconds())[-1])
    for make in range(4):
        try:
            if make == 0:
                timedelta(days=1000000000)
            elif make == 1:
                timedelta(days=10**12)
            elif make == 2:
                timedelta(seconds=float("nan"))
            else:
                timedelta.max * 2
        except (OverflowError, ValueError) as e:
            print(e)


def dates() -> None:
    for d in [date(1, 1, 1), date(1999, 12, 31), date(2000, 2, 29), date(2024, 12, 30), date.max]:
        print(repr(d), d, d.year, d.month, d.day, d.toordinal(), d.weekday(), d.isoweekday(),
              d.ctime(), d.isocalendar(), date.fromordinal(d.toordinal()) == d)
    d = date(2024, 3, 5)
    print(d + timedelta(400), d + -timedelta(days=65), d - date(2023, 1, 1), d.replace(year=2023),
          d.replace(day=31), date.fromisocalendar(2024, 1, 1), date.min, date.resolution)
    print(d < date(2024, 4, 1), d >= date(2024, 3, 5), d == date(2024, 3, 5), d != date.max)
    print(Holiday(2024, 1, 1), repr(Holiday(2024, 1, 1)), Holiday(2024, 1, 1) < d)
    print(f"{d}|{d:%d/%m/%y %A %-d %B %j %U %W %G-W%V-%u %%}|{d.strftime('%e %h %D %F %c %x %X')}")
    print(sorted([d, date(1, 2, 3), date(2000, 1, 1)], key=lambda x: x.toordinal()))
    for y, m, day in [(0, 1, 1), (10000, 1, 1), (2023, 13, 1), (2023, 2, 29), (2023, 4, 0)]:
        try:
            print(date(y, m, day))
        except ValueError as e:
            print(e)
    for text in ["2024-03-05", "20240305", "2024-W10-2", "2024W102", "2024-W10", "2024-3-5", "x", "2024-02-30",
                 "2024-0305", "2024-W54-1", "0001-01-01", "9999-12-31"]:
        try:
            print(text, date.fromisoformat(text))
        except ValueError as e:
            print(e)


def times() -> None:
    values = [time(), time(1), time(13, 5), time(13, 5, 9), time(23, 59, 59, 999999),
              time(12, 30, tzinfo=UTC), time(12, 30, tzinfo=Fixed(-330, "IST-"))]
    for t in values:
        print(repr(t), t, t.hour, t.minute, t.second, t.microsecond, t.utcoffset(), t.tzname(),
              t.strftime("%H:%M:%S.%f %I %p [%z] [%:z] [%Z] %-M"), f"{t:%R}")
    t = time(13, 5, 9, 120000)
    for spec in ["auto", "hours", "minutes", "seconds", "milliseconds", "microseconds"]:
        print(t.isoformat(spec), t.isoformat(timespec=spec))
    print(t.replace(hour=1, fold=1), repr(t.replace(tzinfo=UTC).replace(tzinfo=None)), time.min, time.max)
    print(t < time(14), t == time(13, 5, 9, 120000), time(12, tzinfo=UTC) == time(13, tzinfo=Fixed(60, "+1")))
    try:
        print(t < time(1, tzinfo=UTC))
    except TypeError as e:
        print(e)
    print(t == time(1, tzinfo=UTC))
    for text in ["04:05", "04:05:06.5", "040506", "T04:05+09:00", "04:05Z", "24:00", "04:05:06,123456789-0130",
                 "04", "04:05:06+00:00:00.000001", "24:01", "04:60", "4:05", "04:05+", "04:05+24:00", "04:0506"]:
        try:
            print(text, repr(time.fromisoformat(text)))
        except ValueError as e:
            print(e)


def datetimes() -> None:
    values = [datetime(1, 1, 1), datetime(2024, 3, 5, 13, 4), datetime(2024, 3, 5, 13, 4, 9),
              datetime(2024, 3, 5, 13, 4, 9, 123456), datetime(2024, 3, 5, fold=1),
              datetime(2024, 3, 5, 13, 4, tzinfo=UTC),
              datetime(2024, 3, 5, 13, 4, tzinfo=timezone(timedelta(hours=9), "JST")),
              datetime(2024, 3, 5, 13, 4, tzinfo=Fixed(345, "NPT")), datetime.max]
    for d in values:
        print(repr(d), d, d.date(), d.time(), repr(d.timetz()), d.ctime(), d.utcoffset(), d.tzname(), d.dst())
        print(d.isoformat(), d.isoformat(" ", "minutes"), f"{d:%Y-%m-%dT%H:%M:%S%z %Z %a %b %p}")
    a = datetime(2024, 3, 5, 13, 4, 9, 123456)
    step = timedelta(days=40, hours=23, seconds=59, microseconds=900000)
    print(a + step, a + -step, a - datetime(2000, 1, 1), datetime(2000, 1, 1) - a)
    print(a.replace(year=2000, month=1), a.replace(tzinfo=UTC), a.weekday(), a.toordinal(), a.isocalendar())
    print(datetime.combine(date(2024, 1, 2), time(3, 4)), datetime.combine(date(2024, 1, 2), time(3, 4, tzinfo=UTC)),
          datetime.combine(date(2024, 1, 2), time(3, 4, tzinfo=UTC), tzinfo=None),
          datetime.combine(date(2024, 1, 2), time(3, 4), UTC))
    print(datetime.fromordinal(738000), datetime.fromisocalendar(2024, 10, 2), datetime.min, datetime.resolution)
    try:
        print(datetime.max + timedelta(microseconds=1))
    except OverflowError as e:
        print(e)


def aware() -> None:
    est = timezone(timedelta(hours=-5), "EST")
    jst = timezone(timedelta(hours=9))
    a = datetime(2024, 3, 5, 12, 0, tzinfo=est)
    print(a.astimezone(jst), a.astimezone(UTC), a.astimezone(est) is a)
    b = datetime(2024, 3, 6, 2, 0, tzinfo=jst)
    print(a == b, a < b, a - b, b - a, hash(a) == hash(b), {a: 1}[b])
    naive = datetime(2024, 3, 5, 12, 0)
    print(a == naive, a != naive)
    try:
        print(a < naive)
    except TypeError as e:
        print(e)
    try:
        print(a - naive)
    except TypeError as e:
        print(e)
    print(a.timestamp(), datetime.fromtimestamp(a.timestamp(), jst), datetime.fromtimestamp(-1, UTC),
          datetime.fromtimestamp(1.9999996, UTC), datetime.fromtimestamp(1.5e-6, UTC))
    print(est.fromutc(datetime(2024, 1, 1, 12, tzinfo=est)))
    f = Fixed(90, "F")
    print(f.fromutc(datetime(2024, 1, 1, 12, tzinfo=f)), datetime(2024, 1, 1, 12, tzinfo=f).astimezone(UTC))
    print(repr(UTC), UTC, repr(est), est, repr(jst), jst, repr(timezone(timedelta(0))), repr(timezone(timedelta(0), "Z")))
    print(timezone.min, timezone.max, timezone.utc == UTC, est == timezone(timedelta(hours=-5)), est != jst,
          timezone(timedelta(seconds=-3661, microseconds=-5)))
    try:
        timezone(timedelta(hours=24))
    except ValueError as e:
        print(e)


def parse_datetimes() -> None:
    for text in ["2024-03-05", "2024-03-05T13", "2024-03-05 13:04", "20240305T130409", "2024-03-05T13:04:09.123456",
                 "2024-03-05_13:04:09,5Z", "2024-03-05T13:04:09+09:00", "2024-03-05T13:04:09-0330",
                 "2024-W10-2T01:02", "2024W102T0102", "2024-03-05T24:00", "2024-12-31T24:00:00", "2024-03-05T24:01",
                 "2024-03-05T", "2024-03-05T13:04:09.", "2024-03-05T13:04+", "2024-13-05T13:04", "2024-03-05T13:04:61",
                 "2024-03-05T13:04 ", "24-03-05", "2024-03-05+09:00", "9999-12-31T24:00"]:
        try:
            print(text, repr(datetime.fromisoformat(text)))
        except ValueError as e:
            print(e)


def clocks() -> None:
    before = datetime.now()
    after = datetime.now()
    print(before <= after, date.today().year >= 2025, datetime.now(UTC).tzname(), MINYEAR, MAXYEAR)
    local = datetime(2024, 6, 15, 12, 30, 45, 500000)
    stamp = local.timestamp()
    print(datetime.fromtimestamp(stamp) == local, local.astimezone().timestamp() == stamp,
          local.astimezone(UTC).astimezone().replace(tzinfo=None) == local,
          date.fromtimestamp(stamp) == local.date())


deltas()
dates()
times()
datetimes()
aware()
parse_datetimes()
clocks()
