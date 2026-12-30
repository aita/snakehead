# SPDX-License-Identifier: MIT
# One of the programs the flow of types was reviewed with: no hints, and no type may be outside a set (flow_test.py).
def fib(n):
    a, b = 0, 1
    for _ in range(n):
        a, b = b, a + b
    return a
def fact(n):
    return 1 if n < 2 else n * fact(n - 1)
def mix(seed, n):
    h = seed
    for i in range(n):
        h = (h * 31 + i) ^ (h >> 3)
    return h
def grow(x, n):
    for _ in range(n):
        x = x * 3 + 1
    return x
class Acc:
    def __init__(self):
        self.total = 0
        self.items = []
    def add(self, v):
        self.total += v
        self.items.append(self.total)
a = Acc()
for k in range(70):
    a.add(2 ** k)
print(fib(10), fib(100), fib(300), fact(25), mix(7, 50) % 10 ** 30, grow(1, 10), grow(1, 100), grow(2 ** 62, 2), a.total, a.items[-1] - a.items[-2], a.items[62:66])
print(2 ** 63 - 1 + 1, -(2 ** 63) - 1, (2 ** 64) // 3, (2 ** 64) % 1000, (2 ** 65) >> 2, 1 << 70, (1 << 70) & 0xFF, abs(-(2 ** 63)), int("9" * 30) + 1, hash(2 ** 61 - 1), 2 ** 64 == 2.0 ** 64, 2 ** 64 + 0.0, float(2 ** 70), 3 * 2 ** 62, [2 ** 63][0] * 2, max(2 ** 64, 1.5), divmod(2 ** 70, 7), round(2 ** 64 + 0.5))
i = 2 ** 62
while i < 2 ** 66:
    i += 2 ** 62
    print(i, i % 7, i * i)
