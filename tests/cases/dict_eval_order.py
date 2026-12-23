# SPDX-License-Identifier: MIT
# The order in which keys and values are evaluated: a comprehension the key first, d[k] = v the value first
def k(n: int) -> int:
    print("k", n)
    return n
def v(n: int) -> int:
    print("v", n)
    return n
d = {k(i): v(i + 10) for i in range(2)}
print(d)
e = {k(1): v(2), k(3): v(4)}
e[k(5)] = v(6)
xs = [0, 0]
xs[k(1)] = v(7)
xs[k(0)] += v(8)
e[k(1)] += v(1)
print(e, xs, k(1) + v(2), k(1) < v(2), (k(1), v(2)), [k(1), v(2)], max(k(1), v(2)))
f: dict[int, list[int]] = {k(i): [v(i)] for i in range(2) if v(i) >= 0}
print(f, {str(k(i)): v(i) for i in range(2)})
