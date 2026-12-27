# SPDX-License-Identifier: MIT
# Functions that only a library's object calls: one stored into an attribute of it, which the program never reads
# back. What the function takes and changes must be in the sets all the same.
from collections import defaultdict


class Log:
    def __init__(self):
        self.last = None
        self.made = 0

    def fresh(self):
        self.last = "made"
        self.made += 1
        return self.made


def main():
    log = Log()
    plain = defaultdict()
    plain.default_factory = log.fresh
    print(log.last, log.made)
    print(plain["a"], plain["b"], plain["a"])
    print(log.last, log.made)
    seen = []

    def note():
        seen.append("note")
        return len(seen)

    counts = defaultdict(int)
    counts["x"] += 1
    counts.default_factory = note
    print(counts["x"], counts["y"], seen)


main()
