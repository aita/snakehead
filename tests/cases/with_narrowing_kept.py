from collections.abc import Iterator
from contextlib import contextmanager, suppress


def f(x: int | str) -> str:
    if isinstance(x, int):
        with suppress(ValueError):
            x = x + 1
        return str(x + 1)
    return x


class DB:
    def __init__(self) -> None:
        self.log: list[str] = []


@contextmanager
def tx(db: DB) -> Iterator[DB]:
    db.log.append("begin")
    try:
        yield db
    except Exception:
        db.log.append("rollback")
        raise
    else:
        db.log.append("commit")


def use(db: DB, n: int | None) -> int:
    with tx(db) as d:
        if n is None:
            raise ValueError("none")
        r = n + 1
    return r + n


db = DB()
print(f(1), f("a"), use(db, 3), db.log)
try:
    use(db, None)
except ValueError as e:
    print(e, db.log)
