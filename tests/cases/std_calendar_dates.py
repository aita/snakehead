# calendar: the methods that give dates, against CPython. A typed caller narrows what they give.
import calendar
import datetime

c = calendar.Calendar(firstweekday=6)
for d in c.itermonthdates(2024, 2):
    print(d, d.weekday(), end="; ")
print()
weeks = c.monthdatescalendar(2024, 12)
print(len(weeks))
for week in weeks:
    if isinstance(week, list):
        for one in week:
            if isinstance(one, datetime.date):
                print(one.isoformat(), end=" ")
        print()
year = calendar.Calendar().yeardatescalendar(2023, 4)
print(len(year))
for y, start in [(1, 6), (9999, 0)]:
    try:
        n = 0
        for d in calendar.Calendar(start).itermonthdates(y, 1 if y == 1 else 12):
            n += 1
        print(n)
    except ValueError as e:
        print(e)
