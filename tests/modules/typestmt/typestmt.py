import rows
from rows import Key, Row

type Rows = list[Row]


def show(rows: Rows, k: Key) -> str:
    return f"{k}: {len(rows)}"


def more(r: rows.Row) -> rows.Key:
    return r[0]


print(show([("a", 1)], "k"), more(("z", 2)))
