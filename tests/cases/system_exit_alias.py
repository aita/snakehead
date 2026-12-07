"""sys.exit through an alias of the module (C6 review): `import sys as s; s.exit(...)` ends
its block for narrowing as sys.exit does; uncaught, status 4."""
import sys as s


def plus_one(v: int | None) -> int:
    if v is None:
        s.exit(4)
    return v + 1


print(plus_one(1))
print(plus_one(None))
print("not reached")
