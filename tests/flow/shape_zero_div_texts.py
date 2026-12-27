# SPDX-License-Identifier: MIT
# One of the programs the flow of types was reviewed with: no hints, and no type may be outside a set (flow_test.py).
def tryit(f):
    try:
        return f()
    except (ZeroDivisionError, TypeError, ValueError, OverflowError) as e:
        return type(e).__name__ + ": " + str(e)
def div(a, b):
    return a / b
def fdiv(a, b):
    return a // b
def mod(a, b):
    return a % b
for a, b in [(1, 0), (1.0, 0), (1, 0.0), (True, False), (2 ** 70, 0), (1, "a"), ("a", 0), (None, 1), ([1], 2), (1, None)]:
    print(repr(a), repr(b), tryit(lambda: div(a, b)), "|", tryit(lambda: fdiv(a, b)), "|", tryit(lambda: mod(a, b)), "|", tryit(lambda: divmod(a, b)), "|", tryit(lambda: a ** b), "|", tryit(lambda: a + b), "|", tryit(lambda: a < b))
print(tryit(lambda: int("x")), tryit(lambda: float("y")), tryit(lambda: int(1e400)), tryit(lambda: 0 ** -1), tryit(lambda: 0.0 ** -1), tryit(lambda: 2.0 ** 5000), tryit(lambda: int(float("nan"))))
