# SPDX-License-Identifier: MIT
# snakehead: dynamic
"""re.purge() where re.compile has had another value: the patterns kept are dropped all the same."""
import re

real = re.compile
seen = []


def capture(pattern, flags=0):
    seen.append((pattern, flags))
    return real(pattern, flags)


re.compile = capture
re.compile("a+b")
re.compile(b"a+b", re.I)
re.compile = real
print(len(seen), seen[0])
for pattern, flags in seen:
    a = re.compile(pattern, flags)
    print(a is re.compile(pattern, flags))
    re.purge()
    b = re.compile(pattern, flags)
    print(a is b, a == b)
