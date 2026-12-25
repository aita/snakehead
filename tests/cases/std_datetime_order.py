"""sorted(), sort(), min(), max() and abs() of datetime's classes, without a key=."""

from datetime import UTC, date, datetime, time, timedelta


def main() -> None:
    ds = [date(2024, 3, 1), date(2023, 5, 2), date(2024, 1, 9)]
    print(sorted(ds), min(ds), max(ds), min(ds[0], ds[1]))
    ds.sort(reverse=True)
    print(ds)
    ts = [datetime(2024, 3, 1, 4, tzinfo=UTC), datetime(2023, 5, 2, tzinfo=UTC)]
    print(sorted(ts), max(ts))
    ms = [time(4, 5), time(1, 2, 3)]
    print(sorted(ms), min(ms))
    es = [timedelta(days=-1, seconds=4), timedelta(hours=5), timedelta(0)]
    print(sorted(es), max(es), abs(es[0]), abs(timedelta(1)))


main()
