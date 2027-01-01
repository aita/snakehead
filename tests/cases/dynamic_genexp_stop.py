# snakehead: mode=python
"""A StopIteration raised inside a generator expression of dynamic code is a RuntimeError."""


def stop(x):
    if x == 7:
        return x
    raise StopIteration


def tried(f):
    try:
        return f()
    except (StopIteration, RuntimeError) as e:
        return type(e).__name__


xs = [1, 2]
print(
    tried(lambda: sum(stop(x) for x in xs)),
    tried(lambda: list(stop(x) for x in xs)),
    tried(lambda: set(stop(x) for x in xs)),
    tried(lambda: tuple(stop(x) for x in xs)),
)
print(
    tried(lambda: sorted(stop(x) for x in xs)),
    tried(lambda: min(stop(x) for x in xs)),
    tried(lambda: any(stop(x) for x in xs)),
    tried(lambda: all(stop(x) for x in xs)),
)
print(
    tried(lambda: max(stop(x) for x in xs)),
    tried(lambda: [stop(x) for x in xs]),
    tried(lambda: ",".join(str(stop(x)) for x in xs)),
    sum(x for x in xs),
)
