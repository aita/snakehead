# SPDX-License-Identifier: MIT AND PSF-2.0
# mypy: disable-error-code="empty-body"
"""Concrete date/time and related types.

See http://www.iana.org/time-zones/repository/tz-link.html for
time zone and DST data sources.

Snakehead: date, time, datetime, timedelta, timezone, tzinfo, UTC, MINYEAR and MAXYEAR, typed.
What differs from CPython:

- datetime is not a subclass of date (an override may not change the signature of the method it
  overrides, and datetime's replace(), +, fromordinal() and others do): a datetime is not passed
  where a date is expected, and isinstance(d, date) is False of one. Combine them through date()
  and combine().
- sorted() does not take tuples with a date, a datetime or a timedelta in them yet.
- strftime() is the module's own, with the C locale's names (the directives of C99 and glibc's
  %C %e %g %G %h %k %l %P %s %u %V, and the flags -, _, 0, ^ and a width).
- now(), today(), fromtimestamp(), timestamp() and astimezone() read the C library's local time.
- Not yet: strptime(), timetuple() and utctimetuple() (there is no struct_time),
  utcnow() and utcfromtimestamp() (deprecated), pickling, __replace__ (copy.replace()).

This is CPython 3.14's Lib/_pydatetime.py, with the errors and messages of CPython's C module
(Modules/_datetimemodule.c) where the two differ.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: typed, without __new__, pickling and __slots__; datetime is not derived from date;
strftime() is written here instead of the C library's;
local time comes from two functions of the runtime.
"""

from __future__ import annotations

import math as _math
import sys as _sys
import time as _clock
from typing import ClassVar, Final, NamedTuple, overload

# (what has a name of the runtime's)
from snakehead.pragma import cpp

__all__ = ["date", "datetime", "time", "timedelta", "timezone", "tzinfo", "MINYEAR", "MAXYEAR",
           "UTC", "IsoCalendarDate"]

MINYEAR: Final = 1
MAXYEAR: Final = 9999
_MAXORDINAL: Final = 3652059  # date.max.toordinal()
_DAY_SECONDS: Final = 86400
_US: Final = 1000000
_FIXED: Final[bool] = _sys.maxsize + 1 < 0  # whether an int has a fixed size
_MAX_DAYS: Final[int] = 106481480 if _FIXED else 999999999
_EPOCH_ORDINAL: Final = 719163  # date(1970, 1, 1).toordinal()
_HOUR_24: Final = "minute, second, and microsecond must be 0 when hour is 24"

_DAYS_IN_MONTH: Final = [-1, 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
_DAYS_BEFORE_MONTH: Final = [-1, 0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334]

_MONTHNAMES: Final = ["", "Jan", "Feb", "Mar", "Apr", "May", "Jun",
                      "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
_DAYNAMES: Final = ["", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
_FULL_MONTHNAMES: Final = ["", "January", "February", "March", "April", "May", "June", "July",
                           "August", "September", "October", "November", "December"]
_FULL_DAYNAMES: Final = ["", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday",
                         "Sunday"]


@cpp("snakehead::time::local_offset", allocates=None)
def _local_offset(t: int, /) -> int: ...


@cpp("snakehead::time::local_name_of", raises=False, allocates="allocates a str")
def _local_name(t: int, /) -> str: ...


def _is_leap(year: int) -> bool:
    """year -> 1 if leap year, else 0."""
    return year & 3 == 0 and (year % 100 != 0 or year & 15 == 0)


def _days_before_year(year: int) -> int:
    """year -> number of days before January 1st of year."""
    y = year - 1
    c = y // 100
    return y * 365 + (y >> 2) - c + (c >> 2)


def _days_in_month(year: int, month: int) -> int:
    """year, month -> number of days in that month in that year."""
    if month == 2 and _is_leap(year):
        return 29
    return _DAYS_IN_MONTH[month]


def _days_before_month(year: int, month: int) -> int:
    """year, month -> number of days in year preceding first day of month."""
    return _DAYS_BEFORE_MONTH[month] + (1 if month > 2 and _is_leap(year) else 0)


def _ymd2ord(year: int, month: int, day: int) -> int:
    """year, month, day -> ordinal, considering 01-Jan-0001 as day 1."""
    return _days_before_year(year) + _days_before_month(year, month) + day


_DI400Y: Final = 146097  # number of days in 400 years
_DI100Y: Final = 36524  # ... in 100
_DI4Y: Final = 1461  # ... in 4


def _ord2ymd(n: int) -> tuple[int, int, int]:
    """ordinal -> (year, month, day), considering 01-Jan-0001 as day 1."""
    n -= 1
    n400, n = divmod(n, _DI400Y)
    year = n400 * 400 + 1  # ..., -399, 1, 401, ...
    n100, n = divmod(n, _DI100Y)
    n4, n = divmod(n, _DI4Y)
    n1, n = divmod(n, 365)
    year += n100 * 100 + n4 * 4 + n1
    if n1 == 4 or n100 == 4:
        return year - 1, 12, 31
    leapyear = n1 == 3 and (n4 != 24 or n100 == 3)
    month = (n + 50) >> 5
    preceding = _DAYS_BEFORE_MONTH[month] + (1 if month > 2 and leapyear else 0)
    if preceding > n:  # estimate is too large
        month -= 1
        preceding -= _DAYS_IN_MONTH[month] + (1 if month == 2 and leapyear else 0)
    n -= preceding
    return year, month, n + 1


def _isoweek1monday(year: int) -> int:
    """the ordinal of the Monday starting week 1 of year"""
    thursday = 3
    firstday = _ymd2ord(year, 1, 1)
    firstweekday = (firstday + 6) % 7  # See weekday() above
    week1monday = firstday - firstweekday
    if firstweekday > thursday:
        week1monday += 7
    return week1monday


def _isoweek_to_gregorian(year: int, week: int, day: int) -> tuple[int, int, int]:
    if not MINYEAR <= year <= MAXYEAR:
        raise ValueError(f"year must be in {MINYEAR}..{MAXYEAR}, not {year}")
    if not 0 < week < 53:
        out_of_range = True
        if week == 53:
            # ISO years have 53 weeks in them on years starting with a
            # Thursday and leap years starting on a Wednesday
            first_weekday = _ymd2ord(year, 1, 1) % 7
            if first_weekday == 4 or (first_weekday == 3 and _is_leap(year)):
                out_of_range = False
        if out_of_range:
            raise ValueError(f"Invalid week: {week}")
    if not 0 < day < 8:
        raise ValueError(f"Invalid weekday: {day} (range is [1, 7])")
    day_offset = (week - 1) * 7 + (day - 1)
    ord_day = _isoweek1monday(year) + day_offset
    return _ord2ymd(ord_day)


def _check_ordinal(n: int) -> None:
    if n < 1:
        raise ValueError("ordinal must be >= 1")
    if n > _MAXORDINAL:
        year = _ord2ymd(n)[0]
        raise ValueError(f"year must be in {MINYEAR}..{MAXYEAR}, not {year}")


def _check_date_fields(year: int, month: int, day: int) -> None:
    if not MINYEAR <= year <= MAXYEAR:
        raise ValueError(f"year must be in {MINYEAR}..{MAXYEAR}, not {year}")
    if not 1 <= month <= 12:
        raise ValueError(f"month must be in 1..12, not {month}")
    if 1 <= day <= 28:   # (every month has these)
        return
    dim = _days_in_month(year, month)
    if not 1 <= day <= dim:
        raise ValueError(f"day {day} must be in range 1..{dim} for month {month} in year {year}")


def _check_time_fields(hour: int, minute: int, second: int, microsecond: int, fold: int) -> None:
    if not 0 <= hour <= 23:
        raise ValueError(f"hour must be in 0..23, not {hour}")
    if not 0 <= minute <= 59:
        raise ValueError(f"minute must be in 0..59, not {minute}")
    if not 0 <= second <= 59:
        raise ValueError(f"second must be in 0..59, not {second}")
    if not 0 <= microsecond <= 999999:
        raise ValueError(f"microsecond must be in 0..999999, not {microsecond}")
    if fold != 0 and fold != 1:
        raise ValueError(f"fold must be either 0 or 1, not {fold}")


def _divide_and_round(a: int, b: int) -> int:
    """divide a by b and round result to the nearest integer

    When the ratio is exactly half-way between two integers,
    the even integer is returned.
    """
    q, r = divmod(a, b)
    r *= 2
    greater_than_half = r > b if b > 0 else r < b
    if greater_than_half or r == b and q % 2 == 1:
        q += 1
    return q


def _ratio(x: float) -> tuple[int, int]:
    """float.as_integer_ratio(), the denominator a power of two"""
    if _math.isinf(x):
        raise OverflowError("cannot convert Infinity to integer ratio")
    if _math.isnan(x):
        raise ValueError("cannot convert NaN to integer ratio")
    m, e = _math.frexp(x)
    for i in range(300):
        if m == _math.floor(m):
            break
        m *= 2.0
        e -= 1
    n = int(m)
    if e > 0:
        return n * 2 ** e, 1
    return n, 2 ** -e


def _check_span(us: float) -> None:
    """An int of 64 bits holds a timedelta's microseconds up to 2**63: an error past that, not what wraps."""
    if not -9.2e18 < us < 9.2e18:
        raise OverflowError("a timedelta of more than 2**63 microseconds does not fit (an int has 64 bits)")


def _divided(n: int, x: float) -> int:
    """n / x rounded to the nearest int, a half to even"""
    a, b = _ratio(x)
    if not _FIXED or a == 0:
        return _divide_and_round(b * n, a)
    # an int of 64 bits: a long division, bit by bit
    _check_span(float(n) / x)
    m, e = _math.frexp(_math.fabs(x))
    if e > 62:
        return 0
    d, bits = int(m * 9007199254740992.0), 53 - e
    if bits < 0:
        d, bits = d << -bits, 0
    q, r = divmod(abs(n), d)
    for _ in range(bits):
        q, r = q * 2, r * 2
        if r >= d:
            q, r = q + 1, r - d
    if r > d - r or (r == d - r and q % 2 == 1):
        q += 1
    return -q if (n < 0) != (x < 0.0) else q


def _scaled(n: int, x: float) -> int:
    """n * x rounded to the nearest int, a half to even"""
    if not _FIXED or not _math.isfinite(x):
        a, b = _ratio(x)
        return _divide_and_round(n * a, b)
    # an int of 64 bits: the product of n and x's 53 bits as high * 2**62 + low
    _check_span(float(n) * x)
    m, e = _math.frexp(_math.fabs(x))
    f = int(m * 9007199254740992.0)
    g = abs(n)
    k = 53 - e
    f0, f1, g0, g1 = f & 0x7FFFFFF, f >> 27, g & 0xFFFFFFFF, g >> 32
    high, low = 0, f0 * g0
    for part, shift in ((f1 * g0, 27), (f0 * g1, 32), (f1 * g1, 59)):
        low += (part & ((1 << (62 - shift)) - 1)) << shift
        high += (part >> (62 - shift)) + (low >> 62)
        low &= 0x3FFFFFFFFFFFFFFF
    if k <= 0:
        q, up = low << min(-k, 62), False
    elif k <= 62:
        q, rest, half = (high << (62 - k)) | (low >> k), low & ((1 << k) - 1), 1 << (k - 1)
        up = rest > half or (rest == half and q % 2 == 1)
    elif k <= 122:
        q, rest = high >> (k - 62), high & ((1 << (k - 62)) - 1)
        half = 1 << (k - 63)
        up = rest > half or (rest == half and (low > 0 or q % 2 == 1))
    else:
        q, up = 0, False
    if up:
        q += 1
    return -q if (n < 0) != (x < 0.0) else q


def _class_name(name: str) -> str:
    """a class's name in repr(): with the module for this module's own"""
    if name in ("date", "datetime", "time", "timedelta", "timezone"):
        return f"datetime.{name}"
    return name


# -- strftime ------------------------------------------------------------------------------

def _pad(text: str, width: int, pad: str) -> str:
    if len(text) >= width:
        return text
    fill = pad * (width - len(text))
    if pad == "0" and text.startswith("-"):
        return "-" + fill + text[1:]
    return fill + text


def _number(value: int, digits: int, fill: str, flag: str, width: int) -> str:
    """glibc's padding of a number: to at least digits, or the width given; - pads nothing but to
    a width, with spaces"""
    if flag == "-":
        return _pad(str(value), width, " ")
    if flag == "_":
        fill = " "
    elif flag == "0":
        fill = "0"
    return _pad(str(value), width if width > digits else digits, fill)


def _text(value: str, flag: str, width: int) -> str:
    if flag == "0":
        return _pad(value, width, "0")
    return _pad(value, width, " ")


def _wrap_strftime(format: str, year: int, month: int, day: int, hour: int, minute: int,
                   second: int, microsecond: int, offset: timedelta | None, zone: str) -> str:
    """CPython's own pass over the format, two characters at a time: %f, %z, %:z and %Z, and a
    plain %Y, %G, %C and %F of a year below 1000, which it pads; the rest goes to the C library's
    strftime()"""
    new: list[str] = []
    i = 0
    n = len(format)
    while i < n:
        ch = format[i]
        i += 1
        if ch != "%" or i >= n:
            new.append(ch)
            continue
        ch = format[i]
        i += 1
        if ch == "f":
            new.append(_pad(str(microsecond), 6, "0"))
        elif ch == "z":
            new.append(_format_offset(offset, ""))
        elif ch == ":" and i < n and format[i] == "z":
            i += 1
            new.append(_format_offset(offset, ":"))
        elif ch == "Z":
            new.append(zone.replace("%", "%%"))
        elif ch == "Y" and year < 1000:
            new.append(_pad(str(year), 4, "0"))
        elif ch == "G" and year < 1000:
            new.append(_pad(str(_iso_week(_ymd2ord(year, month, day), year)[0]), 4, "0"))
        elif ch == "C" and year < 1000:
            new.append(_pad(str(year // 100), 2, "0"))
        elif ch == "F" and year < 1000:
            new.append(f"{_pad(str(year), 4, '0')}-{month:02d}-{day:02d}")
        else:
            new.append("%" + ch)
    return _strftime("".join(new), year, month, day, hour, minute, second)


def _iso_week(ordinal: int, year: int) -> tuple[int, int]:
    """(ISO year, ISO week) of a day of the calendar year"""
    week = (ordinal - _isoweek1monday(year)) // 7
    if week < 0:
        year -= 1
        week = (ordinal - _isoweek1monday(year)) // 7
    elif week >= 52 and ordinal >= _isoweek1monday(year + 1):
        year += 1
        week = 0
    return year, week + 1


def _strftime(format: str, year: int, month: int, day: int, hour: int, minute: int,
              second: int) -> str:
    """glibc's strftime() in the C locale, with no time zone"""
    ordinal = _ymd2ord(year, month, day)
    weekday = (ordinal + 6) % 7  # Monday == 0
    yday = ordinal - _days_before_year(year)  # 1-based
    hour12 = (hour + 11) % 12 + 1
    iso_year, week = _iso_week(ordinal, year)
    out: list[str] = []
    i = 0
    n = len(format)
    while i < n:
        ch = format[i]
        i += 1
        if ch != "%":
            out.append(ch)
            continue
        start = i - 1
        if i >= n:
            out.append("%")
            break
        # glibc's flags, width and the modifiers E and O, which change nothing in the C locale
        flag = ""
        upper = False
        while i < n and format[i] in "-_0^#":
            if format[i] == "^":
                upper = True
            elif format[i] != "#":
                flag = format[i]
            i += 1
        width = 0
        while i < n and format[i] in "0123456789" and width < 1000000:
            width = width * 10 + ord(format[i]) - ord("0")
            i += 1
        modifier = ""
        if i < n and format[i] in "EO":
            modifier = format[i]
            i += 1
        if i >= n:
            out.append(_text(format[start:], flag, width))
            break
        ch = format[i]
        i += 1
        done = len(out)
        if modifier == "E" and ch not in "cCnpPrRstTuxXyYzZ%" or (
                modifier == "O" and ch not in "bBCdegGhHIjklmMnpPrRsStTuUVwWyzZ%"):
            out.append(_text(format[start:i], flag, width))
        elif ch == "Y":
            out.append(_number(year, 1, "0", flag, width))
        elif ch == "m":
            out.append(_number(month, 2, "0", flag, width))
        elif ch == "d":
            out.append(_number(day, 2, "0", flag, width))
        elif ch == "H":
            out.append(_number(hour, 2, "0", flag, width))
        elif ch == "M":
            out.append(_number(minute, 2, "0", flag, width))
        elif ch == "S":
            out.append(_number(second, 2, "0", flag, width))
        elif ch == "y":
            out.append(_number(year % 100, 2, "0", flag, width))
        elif ch == "C":
            out.append(_number(year // 100, 1, "0", flag, width))
        elif ch == "j":
            out.append(_number(yday, 3, "0", flag, width))
        elif ch == "e":
            out.append(_number(day, 2, " ", flag, width))
        elif ch == "k":
            out.append(_number(hour, 2, " ", flag, width))
        elif ch == "I":
            out.append(_number(hour12, 2, "0", flag, width))
        elif ch == "l":
            out.append(_number(hour12, 2, " ", flag, width))
        elif ch == "U":
            out.append(_number((yday + 6 - (weekday + 1) % 7) // 7, 2, "0", flag, width))
        elif ch == "W":
            out.append(_number((yday + 6 - weekday) // 7, 2, "0", flag, width))
        elif ch == "V":
            out.append(_number(week, 2, "0", flag, width))
        elif ch == "G":
            out.append(_number(iso_year, 1, "0", flag, width))
        elif ch == "g":
            out.append(_number(iso_year % 100, 2, "0", flag, width))
        elif ch == "u":
            out.append(_number(weekday + 1, 1, "0", flag, width))
        elif ch == "w":
            out.append(_number((weekday + 1) % 7, 1, "0", flag, width))
        elif ch == "s":
            naive = (ordinal - _EPOCH_ORDINAL) * _DAY_SECONDS + hour * 3600 + minute * 60 + second
            out.append(_number(_mktime(naive, 0), 1, " ", flag, width))
        elif ch == "a":
            out.append(_text(_DAYNAMES[weekday + 1], flag, width))
        elif ch == "A":
            out.append(_text(_FULL_DAYNAMES[weekday + 1], flag, width))
        elif ch == "b" or ch == "h":
            out.append(_text(_MONTHNAMES[month], flag, width))
        elif ch == "B":
            out.append(_text(_FULL_MONTHNAMES[month], flag, width))
        elif ch == "p":
            out.append(_text("AM" if hour < 12 else "PM", flag, width))
        elif ch == "P":
            out.append(_text("am" if hour < 12 else "pm", flag, width))
            upper = False
        elif ch == "n":
            out.append(_text("\n", flag, width))
        elif ch == "t":
            out.append(_text("\t", flag, width))
        elif ch == "%":
            out.append(_text("%", flag, width))
        elif ch == "z":
            # (the C library's own %z and %Z: CPython's time tuple gives them nothing to write)
            out.append("")
        elif ch == "Z":
            out.append(_text("", "" if flag == "-" else flag, 0 if flag == "-" else width))
        elif ch == "F":
            # (the width is the whole date's: the year gets what %m-%d leaves of it)
            text = _pad(str(year), width - 6, "0" if flag == "0" else " ")
            out.append(f"{text}-{month:02d}-{day:02d}")
        else:
            composite = ""
            if ch == "D" or ch == "x":
                composite = "%m/%d/%y"
            elif ch == "T" or ch == "X":
                composite = "%H:%M:%S"
            elif ch == "R":
                composite = "%H:%M"
            elif ch == "r":
                composite = "%I:%M:%S %p"
            elif ch == "c":
                # (%c does not pad the year)
                composite = "%a %b %e %H:%M:%S %-Y"
            if composite:
                out.append(_text(_strftime(composite, year, month, day, hour, minute, second),
                                 flag, width))
            else:
                out.append(_text(format[start:i], flag, width))
        if upper:
            for k in range(done, len(out)):
                out[k] = out[k].upper()
    return "".join(out)


def _format_time(hh: int, mm: int, ss: int, us: int, timespec: str) -> str:
    if timespec == "auto":
        # Skip trailing microseconds when us==0.
        timespec = "microseconds" if us else "seconds"
    if timespec == "hours":
        return f"{hh:02d}"
    if timespec == "minutes":
        return f"{hh:02d}:{mm:02d}"
    if timespec == "seconds":
        return f"{hh:02d}:{mm:02d}:{ss:02d}"
    if timespec == "milliseconds":
        return f"{hh:02d}:{mm:02d}:{ss:02d}.{us // 1000:03d}"
    if timespec == "microseconds":
        return f"{hh:02d}:{mm:02d}:{ss:02d}.{us:06d}"
    raise ValueError("Unknown timespec value")


def _format_offset(off: timedelta | None, sep: str) -> str:
    if off is None:
        return ""
    us = off._to_microseconds()
    sign = "+"
    if us < 0:
        sign = "-"
        us = -us
    hh, us = divmod(us, 3600 * _US)
    mm, us = divmod(us, 60 * _US)
    ss, us = divmod(us, _US)
    s = f"{sign}{hh:02d}{sep}{mm:02d}"
    if ss or us:
        s += f"{sep}{ss:02d}"
        if us:
            s += f".{us:06d}"
    return s


# -- parsing isoformat() -------------------------------------------------------------------

def _is_ascii_digit(c: str) -> bool:
    return c != "" and c in "0123456789"


@cpp("snakehead::digits_at", raises=False, allocates=None)
def _digits_at(s: str, pos: int, count: int, /) -> int:
    """the int of the count ASCII digits at pos, or -1"""
    ...


def _digits(s: str, pos: int, count: int) -> int:
    """the int of the count ASCII digits at pos (CPython's C parser takes nothing else)"""
    value = _digits_at(s, pos, count)
    if value < 0:
        raise ValueError("Invalid isoformat string")
    return value


def _parse_plain(s: str) -> _DateTime | None:
    """The datetime of a text such as 2024-05-17T12:30:05 or 2024-05-17 12:30:05.123456, with no time zone; None of
    any other text, right or wrong, and of an hour 24"""
    size = len(s)
    if size != 19 and size != 26 and size != 23:
        return None
    if s[4] != "-" or s[7] != "-" or s[13] != ":" or s[16] != ":":
        return None
    year = _digits_at(s, 0, 4)
    month = _digits_at(s, 5, 2)
    day = _digits_at(s, 8, 2)
    hour = _digits_at(s, 11, 2)
    minute = _digits_at(s, 14, 2)
    second = _digits_at(s, 17, 2)
    us = 0
    if size > 19:
        if s[19] != "." and s[19] != ",":
            return None
        us = _digits_at(s, 20, size - 20)
        if size == 23:
            us *= 1000
    if year < 0 or month < 0 or day < 0 or not 0 <= hour < 24 or minute < 0 or second < 0 or us < 0:
        return None
    return datetime(year, month, day, hour, minute, second, us)


def _find_isoformat_datetime_separator(dtstr: str) -> int:
    # See the comment in _datetimemodule.c:_find_isoformat_datetime_separator
    len_dtstr = len(dtstr)
    if len_dtstr == 7:
        return 7
    if dtstr[4] == "-":
        if dtstr[5] == "W":
            if len_dtstr < 8:
                raise ValueError("Invalid isoformat string")
            if len_dtstr > 8 and dtstr[8] == "-":
                if len_dtstr == 9:
                    raise ValueError("Invalid isoformat string")
                if len_dtstr > 10 and _is_ascii_digit(dtstr[10]):
                    return 8
                return 10
            # YYYY-Www (8)
            return 8
        # YYYY-MM-DD (10)
        return 10
    if dtstr[4] == "W":
        # YYYYWww (7) or YYYYWwwd (8)
        idx = 7
        while idx < len_dtstr:
            if not _is_ascii_digit(dtstr[idx]):
                break
            idx += 1
        if idx < 9:
            return idx
        if idx % 2 == 0:
            return 7
        return 8
    # YYYYMMDD (8)
    return 8


def _parse_isoformat_date(dtstr: str) -> tuple[int, int, int]:
    if len(dtstr) != 7 and len(dtstr) != 8 and len(dtstr) != 10:
        raise ValueError("Invalid isoformat string")
    year = _digits(dtstr, 0, 4)
    has_sep = dtstr[4] == "-"
    pos = 5 if has_sep else 4
    if dtstr[pos:pos + 1] == "W":
        # YYYY-?Www-?D?
        pos += 1
        weekno = _digits(dtstr, pos, 2)
        pos += 2
        dayno = 1
        if len(dtstr) > pos:
            if (dtstr[pos:pos + 1] == "-") != has_sep:
                raise ValueError("Invalid isoformat string")
            pos += 1 if has_sep else 0
            dayno = _digits(dtstr, pos, 1)
        y, m, d = _isoweek_to_gregorian(year, weekno, dayno)
        return y, m, d
    month = _digits(dtstr, pos, 2)
    pos += 2
    if (dtstr[pos:pos + 1] == "-") != has_sep:
        raise ValueError("Invalid isoformat string")
    pos += 1 if has_sep else 0
    # (as CPython's C parser, what comes after the day is not looked at)
    day = _digits(dtstr, pos, 2)
    return year, month, day


def _parse_hh_mm_ss_ff(tstr: str) -> tuple[list[int], bool]:
    """HH[:?MM[:?SS[{.,}fff[fff]]]] as CPython's C parser reads it: the four numbers, and whether
    something is left over (an error, but for the time before a time zone)"""
    len_str = len(tstr)
    comps = [0, 0, 0, 0]
    pos = 0
    has_sep = False
    for comp in range(0, 3):
        comps[comp] = _digits(tstr, pos, 2)
        pos += 2
        if comp == 0:
            has_sep = tstr[pos:pos + 1] == ":"
        if pos >= len_str:
            return comps, False
        c = tstr[pos]
        pos += 1
        if pos >= len_str:
            return comps, True
        if has_sep and c == ":" and comp < 2:
            continue
        if c == "." or c == ",":
            if comp < 2:
                raise ValueError("Invalid isoformat string")
            break
        if has_sep:
            raise ValueError("Invalid isoformat string")
        pos -= 1
    count = min(len_str - pos, 6)
    value = _digits(tstr, pos, count)
    pos += count
    for k in range(count, 6):
        value *= 10
    comps[3] = value
    while pos < len_str and tstr[pos] in "0123456789":
        pos += 1
    return comps, pos < len_str


def _parse_isoformat_time(tstr: str, alone: bool) -> tuple[int, int, int, int, tzinfo | None, bool]:
    """(hour, minute, second, microsecond, tzinfo, the hour was 24); alone: a time with no date"""
    len_str = len(tstr)
    if len_str < 2:
        raise ValueError("Invalid isoformat string")
    tz_pos = tstr.find("-") + 1
    if tz_pos == 0:
        tz_pos = tstr.find("+") + 1
    if tz_pos == 0:
        tz_pos = tstr.find("Z") + 1
    timestr = tstr[:tz_pos - 1] if tz_pos > 0 else tstr
    comps, leftover = _parse_hh_mm_ss_ff(timestr)
    if leftover and tz_pos == 0:
        raise ValueError("Invalid isoformat string")
    hour, minute, second, microsecond = comps[0], comps[1], comps[2], comps[3]
    next_day = False
    if hour == 24:
        if minute == 0 and second == 0 and microsecond == 0:
            hour = 0
            next_day = True
    bad_hour = alone and hour == 24
    tzi: tzinfo | None = None
    if tz_pos == len_str and tstr[-1] == "Z":
        if bad_hour:
            raise ValueError(_HOUR_24)
        tzi = timezone.utc
    elif tz_pos > 0:
        tzstr = tstr[tz_pos:]
        if len(tzstr) == 0 or len(tzstr) == 1 or len(tzstr) == 3 or tstr[tz_pos - 1] == "Z":
            raise ValueError("Invalid isoformat string")
        offs, leftover = _parse_hh_mm_ss_ff(tzstr)
        if leftover:
            raise ValueError("Invalid isoformat string")
        th, tm, ts, tus = offs[0], offs[1], offs[2], offs[3]
        if bad_hour:
            raise ValueError(_HOUR_24)
        # (CPython's C code: an offset of no whole second is UTC, whatever its microseconds)
        if th == 0 and tm == 0 and ts == 0:
            tzi = timezone.utc
        else:
            sign = -1 if tstr[tz_pos - 1] == "-" else 1
            total = sign * ((th * 3600 + tm * 60 + ts) * _US + tus)
            tzi = timezone(timedelta(microseconds=total))
    if bad_hour:
        raise ValueError(_HOUR_24)
    return hour, minute, second, microsecond, tzi, next_day


def _check_finite(x: float) -> None:
    if _math.isnan(x):
        raise ValueError("cannot convert float NaN to integer")
    if _math.isinf(x):
        raise OverflowError("cannot convert float infinity to integer")


# -- timedelta -----------------------------------------------------------------------------

class timedelta:
    """Difference between two datetime values.

    timedelta(days=0, seconds=0, microseconds=0, milliseconds=0, minutes=0, hours=0, weeks=0)

    All arguments are optional and default to 0.
    Arguments may be integers or floats, and may be positive or negative.

    Snakehead: / takes a timedelta and // an int, and there is no abs() yet.
    """

    min: ClassVar[timedelta] = timedelta(-_MAX_DAYS)
    max: ClassVar[timedelta] = timedelta(days=_MAX_DAYS, hours=23, minutes=59, seconds=59,
                                         microseconds=999999)
    resolution: ClassVar[timedelta] = timedelta(microseconds=1)

    def __init__(self, days: int | float = 0, seconds: int | float = 0,
                 microseconds: int | float = 0, milliseconds: int | float = 0,
                 minutes: int | float = 0, hours: int | float = 0,
                 weeks: int | float = 0) -> None:
        d = 0
        s = 0
        us = 0
        if (not _FIXED and isinstance(days, int) and isinstance(seconds, int) and isinstance(microseconds, int)
                and isinstance(milliseconds, int) and isinstance(minutes, int) and isinstance(hours, int) and isinstance(weeks, int)):
            d = weeks * 7 + days
            s = hours * 3600 + minutes * 60 + seconds
            us = milliseconds * 1000 + microseconds
            if not 0 <= us < _US:
                over, us = divmod(us, _US)
                s += over
            if not 0 <= s < _DAY_SECONDS:
                over, s = divmod(s, _DAY_SECONDS)
                d += over
        else:
            # CPython's C constructor: the whole parts are summed in microseconds, exactly, and what
            # the floats leave over is rounded once, half to even, at the end.
            total = 0
            leftover = 0.0
            about = 0.0
            for value, factor in ((microseconds, 1), (milliseconds, 1000), (seconds, _US),
                                  (minutes, 60 * _US), (hours, 3600 * _US),
                                  (days, _DAY_SECONDS * _US), (weeks, 7 * _DAY_SECONDS * _US)):
                if isinstance(value, float):
                    _check_finite(value)
                    frac, whole = _math.modf(value)
                    total += int(whole) * factor
                    about += value * factor
                    if frac != 0.0:
                        frac, whole = _math.modf(float(factor) * frac)
                        total += int(whole)
                        leftover += frac
                else:
                    total += value * factor
                    if _FIXED:
                        about += float(value) * factor
            if _FIXED:
                _check_span(about)
            if leftover != 0.0:
                # round half away from zero, then take a tie to even
                frac, whole = _math.modf(leftover)
                if frac >= 0.5:
                    whole += 1.0
                elif frac <= -0.5:
                    whole -= 1.0
                if _math.fabs(whole - leftover) == 0.5:
                    odd = total & 1
                    half = (leftover + odd) * 0.5
                    frac, whole = _math.modf(half)
                    if frac >= 0.5:
                        whole += 1.0
                    elif frac <= -0.5:
                        whole -= 1.0
                    whole = 2.0 * whole - odd
                total += int(whole)
            q, us = divmod(total, _US)
            d, s = divmod(q, _DAY_SECONDS)

        if not -999999999 <= d <= 999999999:
            if not -2147483648 <= d <= 2147483647:
                raise OverflowError("Python int too large to convert to C int")
            raise OverflowError(f"days={d}; must have magnitude <= 999999999")

        self._days = d
        self._seconds = s
        self._microseconds = us

    def __repr__(self) -> str:
        args: list[str] = []
        if self._days:
            args.append(f"days={self._days}")
        if self._seconds:
            args.append(f"seconds={self._seconds}")
        if self._microseconds:
            args.append(f"microseconds={self._microseconds}")
        if not args:
            args.append("0")
        return f"{_class_name(type(self).__name__)}({', '.join(args)})"

    def __str__(self) -> str:
        mm, ss = divmod(self._seconds, 60)
        hh, mm = divmod(mm, 60)
        s = f"{hh}:{mm:02d}:{ss:02d}"
        if self._days:
            plural = "s" if self._days != 1 and self._days != -1 else ""
            s = f"{self._days} day{plural}, " + s
        if self._microseconds:
            s = s + f".{self._microseconds:06d}"
        return s

    def __format__(self, fmt: str) -> str:
        if fmt:
            raise TypeError("unsupported format string passed to datetime.timedelta.__format__")
        return str(self)

    def total_seconds(self) -> float:
        """Total seconds in the duration."""
        return self._to_microseconds() / 10**6

    # Read-only field accessors
    @property
    def days(self) -> int:
        """Number of days."""
        return self._days

    @property
    def seconds(self) -> int:
        """Number of seconds (>= 0 and less than 1 day)."""
        return self._seconds

    @property
    def microseconds(self) -> int:
        """Number of microseconds (>= 0 and less than 1 second)."""
        return self._microseconds

    def __add__(self, other: timedelta) -> timedelta:
        return timedelta(self._days + other._days, self._seconds + other._seconds,
                         self._microseconds + other._microseconds)

    def __sub__(self, other: timedelta) -> timedelta:
        return timedelta(self._days - other._days, self._seconds - other._seconds,
                         self._microseconds - other._microseconds)

    def __neg__(self) -> timedelta:
        return timedelta(-self._days, -self._seconds, -self._microseconds)

    def __pos__(self) -> timedelta:
        return self

    def __abs__(self) -> timedelta:
        # (abs() of an object is not compiled yet)
        if self._days < 0:
            return -self
        return self

    def __mul__(self, other: int | float) -> timedelta:
        if isinstance(other, float):
            return timedelta(0, 0, _scaled(self._to_microseconds(), other))
        if _FIXED:
            _check_span(float(self._to_microseconds()) * other)
        return timedelta(self._days * other, self._seconds * other, self._microseconds * other)

    def __rmul__(self, other: int | float) -> timedelta:
        return self * other

    def _to_microseconds(self) -> int:
        return (self._days * _DAY_SECONDS + self._seconds) * _US + self._microseconds

    @overload
    def __floordiv__(self, other: timedelta) -> int: ...
    @overload
    def __floordiv__(self, other: int) -> timedelta: ...
    def __floordiv__(self, other: timedelta | int) -> timedelta | int:
        if isinstance(other, timedelta):
            return self._floordiv_by_timedelta(other)
        return self._floordiv_by_int(other)

    # (of an operand whose type is known, the compiler calls these)
    def _floordiv_by_timedelta(self, other: timedelta) -> int:
        return self._to_microseconds() // other._to_microseconds()

    def _floordiv_by_int(self, other: int) -> timedelta:
        return timedelta(0, 0, self._to_microseconds() // other)

    @overload
    def __truediv__(self, other: timedelta) -> float: ...
    @overload
    def __truediv__(self, other: int | float) -> timedelta: ...
    def __truediv__(self, other: timedelta | int | float) -> timedelta | float:
        if isinstance(other, timedelta):
            return self._truediv_by_timedelta(other)
        if isinstance(other, float):
            return self._truediv_by_float(other)
        return self._truediv_by_int(other)

    def _truediv_by_timedelta(self, other: timedelta) -> float:
        return self._to_microseconds() / other._to_microseconds()

    def _truediv_by_float(self, other: float) -> timedelta:
        return timedelta(0, 0, _divided(self._to_microseconds(), other))

    def _truediv_by_int(self, other: int) -> timedelta:
        return timedelta(0, 0, _divide_and_round(self._to_microseconds(), other))

    def __mod__(self, other: timedelta) -> timedelta:
        return timedelta(0, 0, self._to_microseconds() % other._to_microseconds())

    def __divmod__(self, other: timedelta) -> tuple[int, timedelta]:
        q, r = divmod(self._to_microseconds(), other._to_microseconds())
        return q, timedelta(0, 0, r)

    # Comparisons of timedelta objects with other.

    def __eq__(self, other: object) -> bool:
        if isinstance(other, timedelta):
            return (self._days == other._days and self._seconds == other._seconds
                    and self._microseconds == other._microseconds)
        return False

    def __lt__(self, other: timedelta) -> bool:
        return self._to_microseconds() < other._to_microseconds()

    def __le__(self, other: timedelta) -> bool:
        return self._to_microseconds() <= other._to_microseconds()

    def __gt__(self, other: timedelta) -> bool:
        return self._to_microseconds() > other._to_microseconds()

    def __ge__(self, other: timedelta) -> bool:
        return self._to_microseconds() >= other._to_microseconds()

    def __hash__(self) -> int:
        return hash((self._days, self._seconds, self._microseconds))

    def __bool__(self) -> bool:
        return self._days != 0 or self._seconds != 0 or self._microseconds != 0


# -- date ----------------------------------------------------------------------------------

class IsoCalendarDate(NamedTuple):
    year: int
    week: int
    weekday: int

    def __repr__(self) -> str:
        return f"datetime.IsoCalendarDate(year={self.year}, week={self.week}, weekday={self.weekday})"


class date:
    """date(year, month, day) --> date object"""

    min: ClassVar[date] = date(1, 1, 1)
    max: ClassVar[date] = date(9999, 12, 31)
    resolution: ClassVar[timedelta] = timedelta(days=1)

    def __init__(self, year: int, month: int, day: int) -> None:
        _check_date_fields(year, month, day)
        self._year = year
        self._month = month
        self._day = day

    @property
    def year(self) -> int:
        """year (1-9999)"""
        return self._year

    @property
    def month(self) -> int:
        """month (1-12)"""
        return self._month

    @property
    def day(self) -> int:
        """day (1-31)"""
        return self._day

    def toordinal(self) -> int:
        """Return proleptic Gregorian ordinal.

        January 1 of year 1 is day 1.  Only the year, month and day values
        contribute to the result.
        """
        return _ymd2ord(self._year, self._month, self._day)

    def weekday(self) -> int:
        """Return the day of the week represented by the date.
        Monday == 0 ... Sunday == 6
        """
        return (self.toordinal() + 6) % 7

    def isoweekday(self) -> int:
        """Return the day of the week represented by the date.
        Monday == 1 ... Sunday == 7
        """
        return (self.toordinal() + 6) % 7 + 1

    def isocalendar(self) -> IsoCalendarDate:
        """Return a named tuple containing ISO year, week number, and weekday."""
        year = self._year
        week1monday = _isoweek1monday(year)
        today = self.toordinal()
        week, day = divmod(today - week1monday, 7)
        if week < 0:
            year -= 1
            week1monday = _isoweek1monday(year)
            week, day = divmod(today - week1monday, 7)
        elif week >= 52:
            if today >= _isoweek1monday(year + 1):
                year += 1
                week = 0
        return IsoCalendarDate(year, week + 1, day + 1)

    # Additional constructors

    @classmethod
    def fromtimestamp(cls, timestamp: int | float) -> date:
        """Create a date from a POSIX timestamp."""
        t = _floor_seconds(timestamp)
        ordinal = (t + _local_offset(t)) // _DAY_SECONDS + _EPOCH_ORDINAL
        _check_ordinal(ordinal)
        y, m, d = _ord2ymd(ordinal)
        return date(y, m, d)

    @classmethod
    def today(cls) -> date:
        """Current date or datetime:  same as self.__class__.fromtimestamp(time.time())."""
        return date.fromtimestamp(_clock.time())

    @classmethod
    def fromordinal(cls, ordinal: int) -> date:
        """int -> date corresponding to a proleptic Gregorian ordinal."""
        _check_ordinal(ordinal)
        y, m, d = _ord2ymd(ordinal)
        return date(y, m, d)

    @classmethod
    def fromisoformat(cls, date_string: str) -> date:
        """str -> Construct a date from a string in ISO 8601 format."""
        if len(date_string) == 7 or len(date_string) == 8 or len(date_string) == 10:
            try:
                y, m, d = _parse_isoformat_date(date_string)
            except ValueError:
                raise ValueError(f"Invalid isoformat string: {date_string!r}")
            return date(y, m, d)
        raise ValueError(f"Invalid isoformat string: {date_string!r}")

    @classmethod
    def fromisocalendar(cls, year: int, week: int, day: int) -> date:
        """int, int, int -> Construct a date from the ISO year, week number and weekday.

        This is the inverse of the date.isocalendar() function
        """
        y, m, d = _isoweek_to_gregorian(year, week, day)
        return date(y, m, d)

    # Conversions to string

    def __repr__(self) -> str:
        return f"{_class_name(type(self).__name__)}({self._year}, {self._month}, {self._day})"

    def ctime(self) -> str:
        """Return ctime() style string."""
        weekday = self.isoweekday()
        return (f"{_DAYNAMES[weekday]} {_MONTHNAMES[self._month]} "
                f"{self._day:2d} 00:00:00 {self._year:04d}")

    def strftime(self, format: str) -> str:
        """format -> strftime() style string."""
        return _wrap_strftime(format, self._year, self._month, self._day, 0, 0, 0, 0, None, "")

    def __format__(self, fmt: str) -> str:
        if fmt:
            return self.strftime(fmt)
        return str(self)

    def isoformat(self) -> str:
        """Return string in ISO 8601 format, YYYY-MM-DD."""
        return f"{self._year:04d}-{self._month:02d}-{self._day:02d}"

    def __str__(self) -> str:
        return self.isoformat()

    def replace(self, year: int | None = None, month: int | None = None,
                day: int | None = None) -> date:
        """Return date with new specified fields."""
        return date(self._year if year is None else year,
                    self._month if month is None else month,
                    self._day if day is None else day)

    # Comparisons of date objects with other.

    def __eq__(self, other: object) -> bool:
        if isinstance(other, date):
            return self._cmp(other) == 0
        return False

    def __le__(self, other: date) -> bool:
        return self._cmp(other) <= 0

    def __lt__(self, other: date) -> bool:
        return self._cmp(other) < 0

    def __ge__(self, other: date) -> bool:
        return self._cmp(other) >= 0

    def __gt__(self, other: date) -> bool:
        return self._cmp(other) > 0

    def _cmp(self, other: date) -> int:
        if self._year != other._year:
            return 1 if self._year > other._year else -1
        if self._month != other._month:
            return 1 if self._month > other._month else -1
        return 0 if self._day == other._day else 1 if self._day > other._day else -1

    def __hash__(self) -> int:
        return hash((self._year, self._month, self._day))

    # Computations

    def __add__(self, other: timedelta) -> date:
        o = self.toordinal() + other.days
        if 0 < o <= _MAXORDINAL:
            return date.fromordinal(o)
        raise OverflowError("date value out of range")

    def __radd__(self, other: timedelta) -> date:
        return self + other

    @overload
    def __sub__(self, other: date) -> timedelta: ...
    @overload
    def __sub__(self, other: timedelta) -> date: ...
    def __sub__(self, other: date | timedelta) -> date | timedelta:
        """Subtract two dates, or a date and a timedelta."""
        if isinstance(other, timedelta):
            return self._sub_by_timedelta(other)
        return self._sub_by_date(other)

    def _sub_by_date(self, other: date) -> timedelta:
        return timedelta(self.toordinal() - other.toordinal())

    def _sub_by_timedelta(self, other: timedelta) -> date:
        return self + timedelta(-other.days)


def _floor_seconds(timestamp: int | float) -> int:
    if isinstance(timestamp, float):
        if _math.isnan(timestamp):
            raise ValueError("Invalid value NaN (not a number)")
        if not -1e17 < timestamp < 1e17:
            raise OverflowError("timestamp out of range for platform time_t")
        return _math.floor(timestamp)
    if not -100000000000000000 < timestamp < 100000000000000000:
        raise OverflowError("timestamp out of range for platform time_t")
    return timestamp


def _check_utc_offset(offset: timedelta | None) -> timedelta | None:
    if offset is None:
        return None
    us = offset._to_microseconds()
    if not -_DAY_SECONDS * _US < us < _DAY_SECONDS * _US:
        raise ValueError("offset must be a timedelta strictly between "
                         f"-timedelta(hours=24) and timedelta(hours=24), not {offset!r}")
    return offset


# -- time zones ----------------------------------------------------------------------------

class tzinfo:
    """Abstract base class for time zone info objects."""

    def __repr__(self) -> str:
        return f"<{type(self).__name__} object>"

    def tzname(self, dt: datetime | None, /) -> str | None:
        """datetime -> string name of time zone."""
        raise NotImplementedError("a tzinfo subclass must implement tzname()")

    def utcoffset(self, dt: datetime | None, /) -> timedelta | None:
        """datetime -> timedelta showing offset from UTC, negative values indicating West of UTC"""
        raise NotImplementedError("a tzinfo subclass must implement utcoffset()")

    def dst(self, dt: datetime | None, /) -> timedelta | None:
        """datetime -> DST offset as timedelta positive east of UTC."""
        raise NotImplementedError("a tzinfo subclass must implement dst()")

    def fromutc(self, dt: datetime, /) -> datetime:
        """datetime in UTC -> datetime in local time."""
        if dt.tzinfo is not self:
            raise ValueError("fromutc: dt.tzinfo is not self")
        dtoff = dt.utcoffset()
        if dtoff is None:
            raise ValueError("fromutc: non-None utcoffset() result required")
        dtdst = dt.dst()
        if dtdst is None:
            raise ValueError("fromutc: non-None dst() result required")
        delta = dtoff - dtdst
        if delta:
            dt = dt + delta
            dtdst = dt.dst()
            if dtdst is None:
                raise ValueError("fromutc: tz.dst() gave inconsistent results; cannot convert")
        return dt + dtdst


class timezone(tzinfo):
    """Fixed offset from UTC implementation of tzinfo."""

    utc: ClassVar[timezone] = timezone(timedelta(0))
    # bpo-37642: These attributes are rounded to the nearest minute for backwards
    # compatibility, even though the constructor will accept a wider range of
    # values. This may change in the future.
    min: ClassVar[timezone] = timezone(timedelta(microseconds=-86340000000))
    max: ClassVar[timezone] = timezone(timedelta(microseconds=86340000000))

    def __init__(self, offset: timedelta, name: str | None = None) -> None:
        _check_utc_offset(offset)
        self._offset = offset
        self._name = name

    def __eq__(self, other: object) -> bool:
        if isinstance(other, timezone):
            return self._offset == other._offset
        return False

    def __hash__(self) -> int:
        return hash(self._offset)

    def __repr__(self) -> str:
        """Convert to formal string, for repr().

        >>> tz = timezone.utc
        >>> repr(tz)
        'datetime.timezone.utc'
        >>> tz = timezone(timedelta(hours=-5), 'EST')
        >>> repr(tz)
        "datetime.timezone(datetime.timedelta(days=-1, seconds=68400), 'EST')"
        """
        name = self._name
        if name is None:
            if not self._offset:
                return "datetime.timezone.utc"
            return f"datetime.timezone({self._offset!r})"
        return f"datetime.timezone({self._offset!r}, {name!r})"

    def __str__(self) -> str:
        return self._tzname()

    def _tzname(self) -> str:
        name = self._name
        if name is None:
            if not self._offset:
                return "UTC"
            return "UTC" + _format_offset(self._offset, ":")
        return name

    def utcoffset(self, dt: datetime | None, /) -> timedelta | None:
        return self._offset

    def tzname(self, dt: datetime | None, /) -> str | None:
        return self._tzname()

    def dst(self, dt: datetime | None, /) -> timedelta | None:
        return None

    def fromutc(self, dt: datetime, /) -> datetime:
        if dt.tzinfo is not self:
            raise ValueError("fromutc: dt.tzinfo is not self")
        return dt + self._offset


UTC: timezone = timezone.utc


# -- time ----------------------------------------------------------------------------------

class time:
    """time([hour[, minute[, second[, microsecond[, tzinfo]]]]]) --> a time object

    All arguments are optional. tzinfo may be None, or an instance of
    a tzinfo subclass. The remaining arguments may be ints.
    """

    min: ClassVar[time] = time(0, 0, 0)
    max: ClassVar[time] = time(23, 59, 59, 999999)
    resolution: ClassVar[timedelta] = timedelta(microseconds=1)

    def __init__(self, hour: int = 0, minute: int = 0, second: int = 0, microsecond: int = 0,
                 tzinfo: _TZInfo | None = None, *, fold: int = 0) -> None:
        _check_time_fields(hour, minute, second, microsecond, fold)
        self._hour = hour
        self._minute = minute
        self._second = second
        self._microsecond = microsecond
        self._tzinfo = tzinfo
        self._fold = fold

    # Read-only field accessors
    @property
    def hour(self) -> int:
        """hour (0-23)"""
        return self._hour

    @property
    def minute(self) -> int:
        """minute (0-59)"""
        return self._minute

    @property
    def second(self) -> int:
        """second (0-59)"""
        return self._second

    @property
    def microsecond(self) -> int:
        """microsecond (0-999999)"""
        return self._microsecond

    @property
    def tzinfo(self) -> _TZInfo | None:
        """timezone info object"""
        return self._tzinfo

    @property
    def fold(self) -> int:
        return self._fold

    @classmethod
    def fromisoformat(cls, time_string: str) -> time:
        """str -> Construct a time from a string in ISO 8601 format."""
        # The spec actually requires that time-only ISO 8601 strings start with
        # T, but the extended format allows this to be omitted as long as there
        # is no ambiguity with date strings.
        text = time_string[1:] if time_string.startswith("T") else time_string
        try:
            hour, minute, second, microsecond, tz, next_day = _parse_isoformat_time(text, True)
        except ValueError as e:
            if str(e) == "Invalid isoformat string":
                raise ValueError(f"Invalid isoformat string: {time_string!r}")
            raise
        return time(hour, minute, second, microsecond, tz)

    # Comparisons of time objects with other.

    def __eq__(self, other: object) -> bool:
        if isinstance(other, time):
            return self._cmp(other, True) == 0
        return False

    def __le__(self, other: time) -> bool:
        return self._cmp(other, False) <= 0

    def __lt__(self, other: time) -> bool:
        return self._cmp(other, False) < 0

    def __ge__(self, other: time) -> bool:
        return self._cmp(other, False) >= 0

    def __gt__(self, other: time) -> bool:
        return self._cmp(other, False) > 0

    def _cmp(self, other: time, allow_mixed: bool) -> int:
        mytz = self._tzinfo
        ottz = other._tzinfo
        myoff: timedelta | None = None
        otoff: timedelta | None = None
        base_compare = mytz is ottz
        if not base_compare:
            myoff = self.utcoffset()
            otoff = other.utcoffset()
            base_compare = _same_offset(myoff, otoff)
        if base_compare:
            a = (self._hour, self._minute, self._second, self._microsecond)
            b = (other._hour, other._minute, other._second, other._microsecond)
            return 0 if a == b else 1 if a > b else -1
        if myoff is None or otoff is None:
            if allow_mixed:
                return 2  # arbitrary non-zero value
            raise TypeError("can't compare offset-naive and offset-aware times")
        x = self._day_microseconds() - myoff._to_microseconds()
        y = other._day_microseconds() - otoff._to_microseconds()
        return 0 if x == y else 1 if x > y else -1

    def _day_microseconds(self) -> int:
        return (self._hour * 3600 + self._minute * 60 + self._second) * _US + self._microsecond

    def __hash__(self) -> int:
        t = self
        if self._fold:
            t = self.replace(fold=0)
        tzoff = t.utcoffset()
        if tzoff is None:
            return hash((t._day_microseconds(), 0))
        return hash((t._day_microseconds() - tzoff._to_microseconds(), 1))

    # Conversion to string

    def _tzstr(self) -> str:
        """Return formatted timezone offset (+xx:xx) or an empty string."""
        return _format_offset(self.utcoffset(), ":")

    def __repr__(self) -> str:
        if self._microsecond != 0:
            s = f", {self._second}, {self._microsecond}"
        elif self._second != 0:
            s = f", {self._second}"
        else:
            s = ""
        s = f"{_class_name(type(self).__name__)}({self._hour}, {self._minute}{s})"
        tz = self._tzinfo
        if tz is not None:
            s = s[:-1] + f", tzinfo={tz!r})"
        if self._fold:
            s = s[:-1] + ", fold=1)"
        return s

    def isoformat(self, timespec: str = "auto") -> str:
        """Return string in ISO 8601 format, [HH[:MM[:SS[.mmm[uuu]]]]][+HH:MM].

        The optional argument timespec specifies the number of additional
        terms of the time to include.
        """
        s = _format_time(self._hour, self._minute, self._second, self._microsecond, timespec)
        tz = self._tzstr()
        if tz:
            s += tz
        return s

    def __str__(self) -> str:
        return self.isoformat()

    def strftime(self, format: str) -> str:
        """format -> strftime() style string."""
        return _wrap_strftime(format, 1900, 1, 1, self._hour, self._minute, self._second,
                              self._microsecond, self.utcoffset(), self._zone())

    def _zone(self) -> str:
        name = self.tzname()
        return "" if name is None else name

    def __format__(self, fmt: str) -> str:
        if fmt:
            return self.strftime(fmt)
        return str(self)

    # Timezone functions

    def utcoffset(self) -> timedelta | None:
        """Return self.tzinfo.utcoffset(self)."""
        tz = self._tzinfo
        if tz is None:
            return None
        return _check_utc_offset(tz.utcoffset(None))

    def tzname(self) -> str | None:
        """Return self.tzinfo.tzname(self)."""
        tz = self._tzinfo
        if tz is None:
            return None
        return tz.tzname(None)

    def dst(self) -> timedelta | None:
        """Return self.tzinfo.dst(self)."""
        tz = self._tzinfo
        if tz is None:
            return None
        return _check_utc_offset(tz.dst(None))

    def replace(self, hour: int | None = None, minute: int | None = None,
                second: int | None = None, microsecond: int | None = None,
                tzinfo: _TZInfo | bool | None = True, *, fold: int | None = None) -> time:
        """Return time with new specified fields."""
        return time(self._hour if hour is None else hour,
                    self._minute if minute is None else minute,
                    self._second if second is None else second,
                    self._microsecond if microsecond is None else microsecond,
                    _replaced_tz(tzinfo, self._tzinfo),
                    fold=self._fold if fold is None else fold)


def _replaced_tz(new: tzinfo | bool | None, old: tzinfo | None) -> tzinfo | None:
    """replace()'s tzinfo argument: True (the default) keeps the old one"""
    if new is None:
        return None
    if isinstance(new, tzinfo):
        return new
    if not new:
        raise TypeError("tzinfo argument must be None or of a tzinfo subclass, not type 'bool'")
    return old


def _same_offset(a: timedelta | None, b: timedelta | None) -> bool:
    if a is None or b is None:
        return a is None and b is None
    return a == b


# -- datetime ------------------------------------------------------------------------------

# Not derived from date until an override may change its signature (replace(), +,
# fromordinal() and the other class methods differ).
class datetime:
    """datetime(year, month, day[, hour[, minute[, second[, microsecond[,tzinfo]]]]])

    The year, month and day arguments are required. tzinfo may be None, or an
    instance of a tzinfo subclass. The remaining arguments may be ints.

    Snakehead: not a subclass of date (see the module's docstring).
    """

    min: ClassVar[datetime] = datetime(1, 1, 1)
    max: ClassVar[datetime] = datetime(9999, 12, 31, 23, 59, 59, 999999)
    resolution: ClassVar[timedelta] = timedelta(microseconds=1)

    def __init__(self, year: int, month: int, day: int, hour: int = 0, minute: int = 0,
                 second: int = 0, microsecond: int = 0, tzinfo: _TZInfo | None = None, *,
                 fold: int = 0) -> None:
        # (what every month has passes here; the checks say what is wrong of the rest)
        if not (MINYEAR <= year <= MAXYEAR and 1 <= month <= 12 and 1 <= day <= 28):
            _check_date_fields(year, month, day)
        self._year = year
        self._month = month
        self._day = day
        if not (0 <= hour <= 23 and 0 <= minute <= 59 and 0 <= second <= 59 and 0 <= microsecond <= 999999 and 0 <= fold <= 1):
            _check_time_fields(hour, minute, second, microsecond, fold)
        self._hour = hour
        self._minute = minute
        self._second = second
        self._microsecond = microsecond
        self._tzinfo = tzinfo
        self._fold = fold

    @property
    def year(self) -> int:
        """year (1-9999)"""
        return self._year

    @property
    def month(self) -> int:
        """month (1-12)"""
        return self._month

    @property
    def day(self) -> int:
        """day (1-31)"""
        return self._day

    def toordinal(self) -> int:
        """Return proleptic Gregorian ordinal.

        January 1 of year 1 is day 1.  Only the year, month and day values
        contribute to the result.
        """
        return _ymd2ord(self._year, self._month, self._day)

    def weekday(self) -> int:
        """Return the day of the week represented by the date.
        Monday == 0 ... Sunday == 6
        """
        return (self.toordinal() + 6) % 7

    def isoweekday(self) -> int:
        """Return the day of the week represented by the date.
        Monday == 1 ... Sunday == 7
        """
        return (self.toordinal() + 6) % 7 + 1

    def isocalendar(self) -> IsoCalendarDate:
        """Return a named tuple containing ISO year, week number, and weekday."""
        year = self._year
        week1monday = _isoweek1monday(year)
        today = self.toordinal()
        week, day = divmod(today - week1monday, 7)
        if week < 0:
            year -= 1
            week1monday = _isoweek1monday(year)
            week, day = divmod(today - week1monday, 7)
        elif week >= 52:
            if today >= _isoweek1monday(year + 1):
                year += 1
                week = 0
        return IsoCalendarDate(year, week + 1, day + 1)

    # Read-only field accessors
    @property
    def hour(self) -> int:
        """hour (0-23)"""
        return self._hour

    @property
    def minute(self) -> int:
        """minute (0-59)"""
        return self._minute

    @property
    def second(self) -> int:
        """second (0-59)"""
        return self._second

    @property
    def microsecond(self) -> int:
        """microsecond (0-999999)"""
        return self._microsecond

    @property
    def tzinfo(self) -> _TZInfo | None:
        """timezone info object"""
        return self._tzinfo

    @property
    def fold(self) -> int:
        return self._fold

    # Additional constructors

    @classmethod
    def fromtimestamp(cls, timestamp: int | float, tz: _TZInfo | None = None) -> datetime:
        """timestamp[, tz] -> tz's local time from POSIX timestamp."""
        if isinstance(timestamp, float):
            frac, whole = _math.modf(timestamp)
            t = _floor_seconds(whole)
            us = round(frac * 1e6)
        else:
            t = _floor_seconds(timestamp)
            us = 0
        if us >= _US:
            t += 1
            us -= _US
        elif us < 0:
            t -= 1
            us += _US
        utc = tz is not None
        local = t if utc else t + _local_offset(t)
        result = _from_seconds(local, us, tz, 0)
        if tz is None:
            # Probing for fold: the same local time an hour or a day earlier
            max_fold_seconds = 24 * 3600
            probe = t - max_fold_seconds
            earlier = probe + _local_offset(probe)
            # (as CPython, which makes that time: before year 1 it is an error)
            if earlier < -_EPOCH_ORDINAL * _DAY_SECONDS + _DAY_SECONDS:
                raise ValueError(f"year must be in {MINYEAR}..{MAXYEAR}, not 0")
            trans = local - earlier - max_fold_seconds
            if trans < 0:
                probe = t + trans
                if probe + _local_offset(probe) == local:
                    result = _from_seconds(local, us, None, 1)
        else:
            result = tz.fromutc(result)
        return result

    @classmethod
    def now(cls, tz: _TZInfo | None = None) -> datetime:
        """Returns new datetime object representing current time local to tz.

        If no tz is specified, uses local timezone.
        """
        ns = _clock.time_ns()
        t, rest = divmod(ns, 1000000000)
        us = rest // 1000
        if tz is None:
            return datetime.fromtimestamp(t).replace(microsecond=us)
        return tz.fromutc(_from_seconds(t, us, tz, 0))

    @classmethod
    def today(cls) -> datetime:
        """Current date or datetime:  same as self.__class__.fromtimestamp(time.time())."""
        return datetime.now()

    @classmethod
    def fromordinal(cls, ordinal: int) -> datetime:
        """int -> date corresponding to a proleptic Gregorian ordinal."""
        _check_ordinal(ordinal)
        y, m, d = _ord2ymd(ordinal)
        return datetime(y, m, d)

    @classmethod
    def fromisocalendar(cls, year: int, week: int, day: int) -> datetime:
        """int, int, int -> Construct a datetime from the ISO year, week number and weekday."""
        y, m, d = _isoweek_to_gregorian(year, week, day)
        return datetime(y, m, d)

    @classmethod
    def combine(cls, date: _Date, time: _Time, tzinfo: _TZInfo | bool | None = True) -> datetime:
        """date, time -> datetime with same date and time fields"""
        return datetime(date.year, date.month, date.day, time.hour, time.minute, time.second,
                        time.microsecond, _replaced_tz(tzinfo, time.tzinfo), fold=time.fold)

    @classmethod
    def fromisoformat(cls, date_string: str) -> datetime:
        """str -> Construct a datetime from a string in ISO 8601 format."""
        found = _parse_plain(date_string)
        if found is not None:
            return found
        if len(date_string) < 7:
            raise ValueError(f"Invalid isoformat string: {date_string!r}")
        try:
            separator_location = _find_isoformat_datetime_separator(date_string)
            y, m, d = _parse_isoformat_date(date_string[:separator_location])
        except ValueError:
            raise ValueError(f"Invalid isoformat string: {date_string!r}")
        tstr = date_string[separator_location + 1:]
        if not tstr:
            if len(date_string) > separator_location:
                raise ValueError(f"Invalid isoformat string: {date_string!r}")
            return datetime(y, m, d)
        try:
            hour, minute, second, microsecond, tz, next_day = _parse_isoformat_time(tstr, False)
        except ValueError as e:
            if str(e) == "Invalid isoformat string":
                raise ValueError(f"Invalid isoformat string: {date_string!r}")
            raise
        if (next_day or hour == 24) and m <= 12:
            # (CPython's C code looks at the day against the month's length alone here: a day 0
            # of a month 0 goes on to January 1)
            dim = _days_in_month(y, m) if m else 0
            if d <= dim:
                if not next_day:
                    raise ValueError(_HOUR_24)
                d += 1
                if d > dim:
                    d = 1
                    m += 1
                    if m > 12:
                        m = 1
                        y += 1
        return datetime(y, m, d, hour, minute, second, microsecond, tz)

    # Conversions to other types

    def date(self) -> _Date:
        """Return date object with same year, month and day."""
        return date(self._year, self._month, self._day)

    def time(self) -> _Time:
        """Return time object with same time but with tzinfo=None."""
        return time(self._hour, self._minute, self._second, self._microsecond, fold=self._fold)

    def timetz(self) -> _Time:
        """Return time object with same time and tzinfo."""
        return time(self._hour, self._minute, self._second, self._microsecond, self._tzinfo,
                    fold=self._fold)

    def replace(self, year: int | None = None, month: int | None = None, day: int | None = None,
                hour: int | None = None, minute: int | None = None, second: int | None = None,
                microsecond: int | None = None, tzinfo: _TZInfo | bool | None = True, *,
                fold: int | None = None) -> datetime:
        """Return datetime with new specified fields."""
        return datetime(self._year if year is None else year,
                        self._month if month is None else month,
                        self._day if day is None else day,
                        self._hour if hour is None else hour,
                        self._minute if minute is None else minute,
                        self._second if second is None else second,
                        self._microsecond if microsecond is None else microsecond,
                        _replaced_tz(tzinfo, self._tzinfo),
                        fold=self._fold if fold is None else fold)

    def _local_timezone(self) -> timezone:
        if self._tzinfo is None:
            ts = self._mktime()
        else:
            ts = self._naive_seconds() - _EPOCH_ORDINAL * _DAY_SECONDS
            off = self.utcoffset()
            if off is not None:
                ts -= off.days * _DAY_SECONDS + off.seconds
        return timezone(timedelta(seconds=_local_offset(ts)), _local_name(ts))

    def astimezone(self, tz: _TZInfo | None = None) -> datetime:
        """tz -> convert to local time in new timezone tz"""
        mytz = self._tzinfo
        myoffset: timedelta | None = None
        if mytz is not None:
            if mytz is tz:
                return self
            myoffset = mytz.utcoffset(self)
        # Convert self to UTC, and attach the new time zone object.
        if myoffset is None:
            # a naive datetime is local time: the C library's time for it (as CPython's C code,
            # for one that no clock shows too)
            utc = _from_seconds(self._mktime(), self._microsecond, None, 0)
        else:
            utc = self + -myoffset
        if tz is None:
            local = utc.replace(tzinfo=timezone.utc)._local_timezone()
            return local.fromutc(utc.replace(tzinfo=local))
        # Convert from UTC to tz's local time.
        return tz.fromutc(utc.replace(tzinfo=tz))

    # Ways to produce a string.

    def ctime(self) -> str:
        """Return ctime() style string."""
        weekday = self.isoweekday()
        return (f"{_DAYNAMES[weekday]} {_MONTHNAMES[self._month]} {self._day:2d} "
                f"{self._hour:02d}:{self._minute:02d}:{self._second:02d} {self._year:04d}")

    def isoformat(self, sep: str = "T", timespec: str = "auto") -> str:
        """[sep] -> string in ISO 8601 format, YYYY-MM-DDT[HH[:MM[:SS[.mmm[uuu]]]]][+HH:MM].

        sep is used to separate the year from the time, and defaults to 'T'.
        """
        if len(sep) != 1:
            raise TypeError("isoformat() argument 1 must be a unicode character, not str")
        s = f"{self._year:04d}-{self._month:02d}-{self._day:02d}{sep}" + _format_time(
            self._hour, self._minute, self._second, self._microsecond, timespec)
        tz = _format_offset(self.utcoffset(), ":")
        if tz:
            s += tz
        return s

    def __repr__(self) -> str:
        parts = [str(self._year), str(self._month), str(self._day), str(self._hour),
                 str(self._minute)]
        if self._microsecond != 0:
            parts.append(str(self._second))
            parts.append(str(self._microsecond))
        elif self._second != 0:
            parts.append(str(self._second))
        tz = self._tzinfo
        if self._fold:
            parts.append("fold=1")
        if tz is not None:
            parts.append(f"tzinfo={tz!r}")
        return f"{_class_name(type(self).__name__)}({', '.join(parts)})"

    def __str__(self) -> str:
        return self.isoformat(sep=" ")

    def strftime(self, format: str) -> str:
        """format -> strftime() style string."""
        name = self.tzname()
        return _wrap_strftime(format, self._year, self._month, self._day, self._hour, self._minute,
                              self._second, self._microsecond, self.utcoffset(),
                              "" if name is None else name)

    def __format__(self, fmt: str) -> str:
        if fmt:
            return self.strftime(fmt)
        return str(self)

    def timestamp(self) -> float:
        """Return POSIX timestamp as float"""
        if self._tzinfo is None:
            return self._mktime() + self._microsecond / 1e6
        off = self.utcoffset()
        if off is None:
            return self._mktime() + self._microsecond / 1e6
        us = ((self._naive_seconds() - _EPOCH_ORDINAL * _DAY_SECONDS) * _US + self._microsecond
              - off._to_microseconds())
        return us / 10**6

    def _naive_seconds(self) -> int:
        return (self.toordinal() * _DAY_SECONDS + self._hour * 3600 + self._minute * 60
                + self._second)

    def _mktime(self) -> int:
        """Return integer POSIX timestamp."""
        return _mktime(self._naive_seconds() - _EPOCH_ORDINAL * _DAY_SECONDS, self._fold)

    # Timezone functions

    def utcoffset(self) -> timedelta | None:
        """Return self.tzinfo.utcoffset(self)."""
        tz = self._tzinfo
        if tz is None:
            return None
        return _check_utc_offset(tz.utcoffset(self))

    def tzname(self) -> str | None:
        """Return self.tzinfo.tzname(self)."""
        tz = self._tzinfo
        if tz is None:
            return None
        return tz.tzname(self)

    def dst(self) -> timedelta | None:
        """Return self.tzinfo.dst(self)."""
        tz = self._tzinfo
        if tz is None:
            return None
        return _check_utc_offset(tz.dst(self))

    # Comparisons of datetime objects with other.

    def __eq__(self, other: object) -> bool:
        if isinstance(other, datetime):
            return self._cmp(other, True) == 0
        return False

    def __le__(self, other: datetime) -> bool:
        return self._cmp(other, False) <= 0

    def __lt__(self, other: datetime) -> bool:
        return self._cmp(other, False) < 0

    def __ge__(self, other: datetime) -> bool:
        return self._cmp(other, False) >= 0

    def __gt__(self, other: datetime) -> bool:
        return self._cmp(other, False) > 0

    def _cmp(self, other: datetime, allow_mixed: bool) -> int:
        mytz = self._tzinfo
        ottz = other._tzinfo
        myoff: timedelta | None = None
        otoff: timedelta | None = None
        base_compare = mytz is ottz
        if not base_compare:
            myoff = self.utcoffset()
            otoff = other.utcoffset()
            # Assume that allow_mixed means that we are called from __eq__
            if allow_mixed:
                if not _same_offset(myoff, self.replace(fold=1 - self._fold).utcoffset()):
                    return 2
                if not _same_offset(otoff, other.replace(fold=1 - other._fold).utcoffset()):
                    return 2
            base_compare = _same_offset(myoff, otoff)
        if base_compare:
            # (field by field, the first that differs decides)
            if self._year != other._year:
                return 1 if self._year > other._year else -1
            if self._month != other._month:
                return 1 if self._month > other._month else -1
            if self._day != other._day:
                return 1 if self._day > other._day else -1
            if self._hour != other._hour:
                return 1 if self._hour > other._hour else -1
            if self._minute != other._minute:
                return 1 if self._minute > other._minute else -1
            if self._second != other._second:
                return 1 if self._second > other._second else -1
            a, b = self._microsecond, other._microsecond
            return 0 if a == b else 1 if a > b else -1
        if myoff is None or otoff is None:
            if allow_mixed:
                return 2  # arbitrary non-zero value
            raise TypeError("can't compare offset-naive and offset-aware datetimes")
        x = self._naive_seconds() * _US + self._microsecond - myoff._to_microseconds()
        y = other._naive_seconds() * _US + other._microsecond - otoff._to_microseconds()
        return 0 if x == y else 1 if x > y else -1

    # Computations

    def __add__(self, other: timedelta) -> datetime:
        """Add a datetime and a timedelta."""
        y, m, d = self._year, self._month, self._day + other._days
        rem = self._hour * 3600 + self._minute * 60 + self._second + other._seconds
        us = self._microsecond + other._microseconds
        if us >= _US:
            us -= _US
            rem += 1
        if rem >= _DAY_SECONDS:
            rem -= _DAY_SECONDS
            d += 1
        if not 1 <= d <= 28:   # (every month has these)
            ordinal = _ymd2ord(y, m, 1) + d - 1
            if not 0 < ordinal <= _MAXORDINAL:
                raise OverflowError("date value out of range")
            y, m, d = _ord2ymd(ordinal)
        hour, rem = divmod(rem, 3600)
        minute, second = divmod(rem, 60)
        return datetime(y, m, d, hour, minute, second, us, self._tzinfo)

    def __radd__(self, other: timedelta) -> datetime:
        return self + other

    @overload
    def __sub__(self, other: datetime) -> timedelta: ...
    @overload
    def __sub__(self, other: timedelta) -> datetime: ...
    def __sub__(self, other: datetime | timedelta) -> datetime | timedelta:
        """Subtract two datetimes, or a datetime and a timedelta."""
        if isinstance(other, timedelta):
            return self._sub_by_timedelta(other)
        return self._sub_by_datetime(other)

    def _sub_by_timedelta(self, other: timedelta) -> datetime:
        return self + -other

    def _sub_by_datetime(self, other: datetime) -> timedelta:
        if self._tzinfo is other._tzinfo:
            days = 0 if self._year == other._year and self._month == other._month else (
                _ymd2ord(self._year, self._month, 0) - _ymd2ord(other._year, other._month, 0))
            return timedelta(days + self._day - other._day,
                             (self._hour - other._hour) * 3600 + (self._minute - other._minute) * 60 + self._second - other._second,
                             self._microsecond - other._microsecond)
        base = (self._naive_seconds() - other._naive_seconds()) * _US + (
            self._microsecond - other._microsecond)
        myoff = self.utcoffset()
        otoff = other.utcoffset()
        if _same_offset(myoff, otoff):
            return timedelta(microseconds=base)
        if myoff is None or otoff is None:
            raise TypeError("can't subtract offset-naive and offset-aware datetimes")
        return timedelta(microseconds=base - myoff._to_microseconds() + otoff._to_microseconds())

    def __hash__(self) -> int:
        t = self
        if self._fold:
            t = self.replace(fold=0)
        tzoff = t.utcoffset()
        us = t._naive_seconds() * _US + t._microsecond
        if tzoff is None:
            return hash((us, 0))
        return hash((us - tzoff._to_microseconds(), 1))


_Date = date
_Time = time
_TZInfo = tzinfo
_DateTime = datetime


def _from_seconds(t: int, us: int, tz: tzinfo | None, fold: int) -> datetime:
    """the datetime t seconds after 1970-01-01 00:00"""
    days, rem = divmod(t, _DAY_SECONDS)
    ordinal = days + _EPOCH_ORDINAL
    _check_ordinal(ordinal)
    y, m, d = _ord2ymd(ordinal)
    hh, rem = divmod(rem, 3600)
    mm, ss = divmod(rem, 60)
    return datetime(y, m, d, hh, mm, ss, us, tz, fold=fold)


def _mktime(t: int, fold: int) -> int:
    """the POSIX time of the local time t seconds after 1970-01-01 00:00"""
    max_fold_seconds = 24 * 3600

    a = _local_offset(t)
    u1 = t - a
    t1 = u1 + _local_offset(u1)
    b = 0
    if t1 == t:
        # We found one solution, but it may not be the one we need.
        # Look either for an earlier solution (if `fold` is 0), or a
        # later one (if `fold` is 1).
        u2 = u1 + (max_fold_seconds if fold else -max_fold_seconds)
        b = _local_offset(u2)
        if a == b:
            return u1
    else:
        b = t1 - u1
    u2 = t - b
    t2 = u2 + _local_offset(u2)
    if t2 == t:
        return u2
    if t1 == t:
        return u1
    # We have found both offsets a and b, but neither t - a nor t - b is
    # the right local time.  Return the one that gives the result
    # before the gap (fold 0) or after it (fold 1).
    return min(u1, u2) if fold else max(u1, u2)
