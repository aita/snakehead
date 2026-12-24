# SPDX-License-Identifier: MIT
# int-size: 64
"""timedelta times a float, whose exact product takes more than 64 bits though the result does not."""
from datetime import datetime, timedelta


def main() -> None:
    spans = [timedelta(days=1), timedelta(days=-20000, microseconds=7), timedelta(microseconds=1), timedelta(microseconds=-3),
             timedelta(microseconds=5), timedelta(days=100000000), timedelta(0), timedelta(microseconds=2**53 + 1)]
    for x in (0.1, 0.3, 1.5, 1e-3, 3.7, -0.7, 1e-20, 2.5, 0.5, -0.5, 0.0, 1.0, 5e-324, 1e-17, 2.0**-64, 2.0**-63, 1.5 * 2.0**-65, 0.9999999999999999):
        for d in spans:
            if abs(d.total_seconds() * x) < 9e12:
                print(x, d * x)
    print(timedelta(microseconds=1) * 1e18, timedelta(microseconds=-7) * 1e17, timedelta(days=3) * 100000)
    whole = datetime(9999, 12, 31) - datetime(1, 1, 1)
    print(whole, whole * 0.123, whole * 20, whole // 7, whole / timedelta(days=1), timedelta(weeks=1.5, hours=-0.3))


main()
