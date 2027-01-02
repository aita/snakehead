# snakehead: mode=python
"""sum() of floats: compensated from an int or a float on, plain additions after a bool as the start or an int past 64 bits."""
xs = [0.1] * 10


def total(values, start):
    return sum(values, start)


print(total(xs, True), total(xs, False), total(xs, 1), total(xs, 1.0), total(xs, 0))
print(sum(xs, True), sum((x for x in xs), True), sum(tuple(xs), start=True))
print(sum([1, 2], True), sum([], True), sum([True, 2, 0.5]))
print(sum([True] + xs), sum([1, True] + xs), sum([0.1, True] + xs))
print(sum([2**70] + xs), sum([2**70, 0.1, 0.1, -2**70]), sum([2**70, -2**70] + xs), sum([2**63 - 1, 1, -2**63] + xs))
print(sum([2**62, 2**61, -2**62] + xs), sum([0.1, 0.1, 2**70, 0.1]))
