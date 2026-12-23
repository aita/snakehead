"""A module that takes a while to run its top."""
total = 0
table: list[str] = []
for i in range(300000):
    total += i % 3
for i in range(1000):
    table.append(f"{i}")
state = "READY"


def report() -> str:
    return f"{len(table)} {total} {state}"
