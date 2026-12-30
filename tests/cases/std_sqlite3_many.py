"""executemany() of tuples that typed code made: each as sqlite3 takes it, an int beside a str."""

import sqlite3

con = sqlite3.connect(":memory:")
con.execute("create table t (v int, s text)")
con.executemany("insert into t values (?, ?)", [(i * 3, "text " + str(i)) for i in range(5)])
rows = [(i * 3 + 1, "kept " + str(i)) for i in range(2)]
con.executemany("insert into t values (?, ?)", rows)
unnamed: list[tuple[int, str | None]] = [(n, None) for n in range(2)]
con.executemany("insert into t values (?, ?)", unnamed)
for row in con.execute("select v, s from t order by v, s"):
    if isinstance(row, tuple):
        v, s = row
        if isinstance(v, int):
            print(v, s if isinstance(s, str) else "none")
