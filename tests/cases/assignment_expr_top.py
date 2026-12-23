# SPDX-License-Identifier: MIT
"""Assignment expressions at a module's top."""

data = [3, 1, 2]
if (n := len(data)) > 2:
    print("long", n)
print(n + (n := 7) + n)
while (item := data.pop()) != 3:
    print(item)
print(item)
total = 0
print([total := total + v for v in range(4)], total)


def use() -> int:
    global total
    return (total := total + 1) + total


print(use(), total)
print(total + (total := 1) + use())
if (k := total) > 1 or (k := 0) == 0:
    print(k)
