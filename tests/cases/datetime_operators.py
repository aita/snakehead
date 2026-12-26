# The operators of dates, datetimes and timedeltas, each way round.
from datetime import date, datetime, timedelta

d, t, H = date(2024, 3, 1), datetime(2024, 3, 1, 1), timedelta(hours=1)
print(d - timedelta(days=1), d - timedelta(hours=1), d - date(2023, 1, 1), t - H, t - timedelta(days=60, microseconds=3), t - datetime(2020, 1, 1))
print(timedelta(1) + d, H + t, H + H, H - H * 3)
print(2 * H, 1.5 * H, H * 0.5, H / 2, H / 0.7, H / H, H / timedelta(minutes=7), H // timedelta(minutes=7), H // 7, H % timedelta(minutes=7), H / 7)
print(divmod(H, timedelta(minutes=7)), abs(-H), +H, -H, sum([H, H], timedelta()))
d -= timedelta(days=3)
t -= H
t += 2 * H
d += timedelta(5)
print(d, t, d - d, (t - t).total_seconds())
try:
    print(H / 0)
except ZeroDivisionError as e:
    print(e)
try:
    print(H // timedelta())
except ZeroDivisionError as e:
    print(e)
try:
    print(H / float("nan"))
except ValueError as e:
    print(e)
try:
    print(date.min - timedelta(1))
except OverflowError as e:
    print(e)
try:
    print(datetime.min - H)
except OverflowError as e:
    print(e)
print(sorted([date(2024, 2, 1), date(2023, 1, 1)]), min(t, t - H), max([H, 2 * H]))
