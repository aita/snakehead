# expect: ValueError: [5|05| 5|Mar|03/05/24|Tue Mar  5 09:07:03 2024|9|7]
# glibc's specifiers and flags, the same on every platform (CPython on Windows raises for them, so
# std_datetime does not compare them).
from datetime import datetime

d = datetime(2024, 3, 5, 9, 7, 3)
raise ValueError("[" + "|".join([d.strftime(f) for f in ["%-d", "%d", "%e", "%h", "%D", "%c", "%-H", "%-M"]]) + "]")
