# SPDX-License-Identifier: MIT
"""calendar from typed code: a month as text and as HTML, and the functions on dates (CPython's own
tests of it are run by tests/cpython_lib_test.py)."""
import calendar


class Marked(calendar.TextCalendar):
    """A subclass of a dynamic module's class, in typed code"""


def main() -> None:
    print(calendar.month(2024, 2), end="")
    print(calendar.isleap(1900), calendar.isleap(2000), calendar.leapdays(1900, 2025), calendar.monthrange(2024, 2)[1])
    print([int(calendar.weekday(2024, m, 1)) for m in range(1, 13)])
    sunday = calendar.TextCalendar(calendar.SUNDAY)
    print(sunday.formatmonth(2025, 8, w=3, l=2), end="")
    print(calendar.calendar(2025, m=4))
    print(calendar.HTMLCalendar().formatmonth(2023, 10))
    print(calendar.timegm((2024, 5, 6, 7, 8, 9)), calendar.timegm((1969, 12, 31, 23, 59, 59)))
    print(len(calendar.monthcalendar(2024, 2)), [d for d in calendar.Calendar(3).iterweekdays()])
    try:
        calendar.monthrange(2024, 13)
    except ValueError as e:
        print(e)
    try:
        calendar.setfirstweekday(9)
    except calendar.IllegalWeekdayError as e:
        print(e, e.weekday)
    print(Marked(6).formatweekheader(2))


if __name__ == "__main__":
    main()
