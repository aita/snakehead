# SPDX-License-Identifier: MIT
# snakehead: mode=python
def f(row):
    a = bytes((row[0], 66))
    b = bytes([row[0], 1])
    c = bytearray((row[0], 67))
    print(a, b, c, bytes(row), bytes(x + 1 for x in row))


f([65, 66])
for bad in ([300], ["a"]):
    try:
        f(bad)
    except (ValueError, TypeError) as e:
        print(type(e).__name__, e)
