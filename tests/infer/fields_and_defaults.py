# SPDX-License-Identifier: MIT
"""Fields that a comprehension gives, defaults read from the module's variables, a tuple walked, and clamping."""

WIDTH = 4
RATE = 0.5


def clamp(low, x, high):
    return max(low, min(x, high))


def total(row):
    n = 0
    for v in row:
        n += v
    return n


class Level:
    def __init__(self, points, width=WIDTH, rate=RATE * 2):
        self.points = [(float(x), float(y)) for x, y in points]
        self.width = width
        self.rate = rate

    def first(self):
        return self.points[0]


def main():
    level = Level([(1, 2), (3, 4)])
    for p in level.points:
        print(p)
    print(level.first(), level.width, level.rate, Level([(5, 6)], 7).width)
    print(clamp(0, 9, WIDTH), clamp(0.0, 0.25, 1.0), total((1, 2, 3)), total((4, 5)))


if __name__ == "__main__":
    main()
