# SPDX-License-Identifier: MIT
import derive_api as api


class Quiet(api.Plugin):
    """An __init__ that calls none: the program's class has none."""

    title = "quiet"

    def __init__(self):
        self.seen = []

    def run(self, x):
        self.seen.append(x)
        return None if x > 5 else super().run(x) * 10


class Loud(api.Plugin):
    title = "loud"

    def start(self):
        super().start()
        print("LOUD", self.title)

    def __repr__(self):
        return "Loud!"


class Count(api.Task):
    def setup(self):
        self.steps = []

    def step(self):
        self.steps.append(self.n)
        self.n -= 1
        return self.n

    @property
    def done(self):
        return self.n <= 0


class Half(api.Task):
    def step(self):
        return 1


class Whole(Half):
    done = True


class Box(api.Item):
    def total(self):
        return super().total() + 100


class Best(api.Item):
    def __init__(self, key):
        super().__init__(key, 7)
        self.more = key * 2


def main():
    q = Quiet()
    print(api.work(q, 1), api.work(q, 9), q.seen)
    loud = Loud()
    print(api.work(loud, 1), loud, f"{loud}", [loud])
    c = Count(4)
    print(api.finish(c), c.steps, c.done)
    for cls in (Half, api.Task):
        try:
            cls(1)
        except TypeError as e:
            print(e)
    items = [Box("a", 1), Best("b"), api.Item("c", 5)]
    print(api.total(items), items[1], items[1].more, items[0] == Box("a", 1), items[0] == Box("a", 2), items[1].key)
