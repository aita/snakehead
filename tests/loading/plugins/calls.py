"""Functions that the program's typed code takes, as Callables (../typed.py, ../callbacks.py)."""
import typed


class Counter:
    def __init__(self):
        self.n = 0

    def step(self, by):
        self.n += by
        return self.n

    def title(self, text):
        return f"{text.title()} {self.n}"

    def half(self, x):
        return x / 2 + self.n


def shout(text, end="!"):
    return text.upper() + end


def register(events):
    c = Counter()
    events.on("shout", shout)
    events.on("lambda", lambda t: f"<{t}>")
    events.on("method", c.title)
    events.on("same", typed.quote)
    events.on("fails", lambda t: t[100])
    events.counted = c.step
    events.points = lambda p, n: typed.Point(p.x + n, p.name * n)
    events.later(lambda: c.step(100))
    events.maybe(None)
    events.maybe(c.half)
    return c
