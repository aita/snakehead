"""executemany() of tuples that typed code made: each as sqlite3 takes it, an int beside a str."""

import sqlite3

con = sqlite3.connect(":memory:")
con.execute("create table t (v int, s text)")
rows = [(i * 3, "text " + str(i)) for i in range(5)]
con.executemany("insert into t values (?, ?)", rows)
con.executemany("insert into t values (?, ?)", [(n, None) for n in range(2)])
for row in con.execute("select v, s from t order by v, s"):
    if isinstance(row, tuple):
        v, s = row
        if isinstance(v, int):
            print(v, s if isinstance(s, str) else "none")
