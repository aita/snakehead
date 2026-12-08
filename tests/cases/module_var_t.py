"""A module variable named t holds a reference: the tracer's parameter must not hide it."""

t: list[int] = [1, 2, 3]
print(t)
print(t[0] + t[2])
