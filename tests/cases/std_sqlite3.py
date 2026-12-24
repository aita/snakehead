# sqlite3 against CPython: values of each kind there and back, parameters, cursors, transactions and
# the errors. Nothing of it depends on SQLite's version.
import sqlite3
from collections.abc import Iterator
from typing import Any


def show(v: object) -> str:
    """a value of a row, with its type"""
    if v is None:
        return "None"
    if isinstance(v, bool):
        return f"bool {v}"
    if isinstance(v, int):
        return f"int {v}"
    if isinstance(v, float):
        return f"float {v!r}"
    if isinstance(v, str):
        return f"str {v!r}"
    return "other"


def values_of(row: Any) -> list[str]:
    """a row's values shown: an Any, which is a tuple where there is no row_factory"""
    if isinstance(row, tuple):
        return [show(v) for v in row]
    return ["no row"]


def rows(cur: sqlite3.Cursor) -> str:
    return "; ".join([", ".join(values_of(row)) for row in cur])


def values(con: sqlite3.Connection) -> None:
    given: list[Any] = [None, True, 0, -1, 2**63 - 1, -(2**63), 0.1, -0.0, 1e308, float("inf"), "", "a\0b", "caf\u00e9 \U0001f40d", "x" * 5000]
    for v in given:
        cur = con.execute("select ?, typeof(?1), length(cast(?1 as blob))", [v])
        print(rows(cur)[:80])
    print(rows(con.execute("select x'00ff10' is not null, typeof(x'00ff10'), 1/0, 7/2, 7/2.0")))
    cur = con.execute("select ? = x'000102ff', typeof(?1), hex(?1)", (b"\0\1\2\xff",))
    print(rows(cur))
    cur = con.execute("select typeof(?), hex(?1)", (bytearray(b"ab"),))
    print(rows(cur))


def parameters(con: sqlite3.Connection) -> None:
    print(rows(con.execute("select :a + :b, :a", {"a": 3, "b": 4, "unused": 5})))
    print(rows(con.execute("select ?2, ?1", ("first", "second"))))
    nested: list[Any] = [1]
    wrong: list[Any] = [nested]
    for turn in range(9):
        try:
            if turn == 0:
                con.execute("select ?", (1, 2))
            elif turn == 1:
                con.execute("select ?, ?")
            elif turn == 2:
                con.execute("select :a", {"b": 1})
            elif turn == 3:
                con.execute("select ?", {"a": 1})
            elif turn == 4:
                con.execute("select ?", (2**63,))
            elif turn == 5:
                con.execute("select ?", wrong)
            elif turn == 6:
                con.execute("select ?", "ab")
            elif turn == 7:
                con.execute("select 1; select 2")
            else:
                con.execute("select 1 \0")
            print(turn, "no error")
        except (sqlite3.Error, OverflowError) as e:
            print(turn, type(e).__name__, e)
    print(rows(con.execute(" /* a comment */ select 1; -- and one after it\n /* another */ ")))
    print(rows(con.execute("")), con.execute("-- nothing").fetchone() is None)


def cursors(con: sqlite3.Connection) -> None:
    cur = con.cursor()
    print(cur.rowcount, cur.lastrowid, cur.description is None, cur.arraysize)
    cur.execute("create table t (id integer primary key, name text unique, x real)")
    print(cur.rowcount, cur.description is None, con.in_transaction)
    cur.execute("insert into t (name, x) values ('zero', 0)")
    print(cur.rowcount, cur.lastrowid, con.in_transaction)
    cur.executemany("insert into t (name, x) values (?, ?)", [("one", 1.0), ("two", 2.0), ("three", 3.0)])
    print(cur.rowcount, cur.lastrowid, con.total_changes)
    cur.executemany("insert into t (name, x) values (:n, :v)", [{"n": "four", "v": 4}, {"n": "five", "v": 5}])
    cur.execute("update t set x = x + 1 where id > ?", (3,))
    print(cur.rowcount)
    con.commit()
    print(con.in_transaction)
    cur.execute("select id, name as title, x * 2 from t order by id")
    names = cur.description
    if names is not None:
        print(len(names))
    first = cur.fetchone()
    print(values_of(first))
    print(len(cur.fetchmany()), len(cur.fetchmany(2)), len(cur.fetchall()), cur.fetchone() is None, len(cur.fetchall()))
    # two cursors in the middle of one statement
    a = con.execute("select id from t order by id")
    b = con.execute("select id from t order by id")
    out: list[str] = []
    for _ in range(3):
        for c in (a, b):
            out += values_of(c.fetchone())
    print(out)
    # a cursor used again in the middle of its rows
    a.execute("select name from t where id = 2")
    print(rows(a), rows(b))
    cur.execute("insert into t (name) values ('six') returning id, name")
    print(rows(cur), cur.rowcount)
    con.rollback()
    print(rows(con.execute("select count(*) from t")))
    cur.close()
    try:
        cur.fetchone()
    except sqlite3.ProgrammingError as e:
        print(e)


def errors(con: sqlite3.Connection) -> None:
    for sql in ["insert into t (id) values (1)", "insert into t (name) values ('one')", "select * from missing", "selec 1",
                "select abs(-9223372036854775808)", "insert into t (id) values ('no int')"]:
        try:
            con.execute(sql)
            print("no error")
        except sqlite3.Error as e:
            print(type(e).__name__, e, e.sqlite_errorcode, e.sqlite_errorname, isinstance(e, sqlite3.DatabaseError))
    # an error in the middle of the rows
    cur = con.execute("select abs(column1) from (values (1), (-2), (-9223372036854775808), (4))")
    got = 0
    try:
        for row in cur:
            got += 1
    except sqlite3.OperationalError as e:
        print(got, e)
    cur = con.execute("select cast(x'61ff62' as text) as c")
    try:
        cur.fetchone()
    except sqlite3.OperationalError as e:
        print(e)
    try:
        con.executemany("select ?", [(1,)])
    except sqlite3.ProgrammingError as e:
        print(e)
    con.rollback()


def nothing(cursor: sqlite3.Cursor, row: tuple[Any, ...]) -> Any:
    return None


def nones() -> None:
    # a row_factory may give None, which is a row and not the end
    con = sqlite3.connect(":memory:")
    con.row_factory = nothing
    sql = "select 1 union all select 2 union all select 3"
    print([v is None for v in con.execute(sql).fetchall()], len(con.execute(sql).fetchmany(2)), len([1 for _ in con.execute(sql)]))
    cur = sqlite3.Cursor(con)
    print(cur.row_factory is None, con.cursor().row_factory is None, values_of(cur.execute(sql).fetchone()))


def levels() -> None:
    con = sqlite3.connect(":memory:", isolation_level="IMMEDIATE")
    seen = [con.isolation_level]
    con.isolation_level = "EXCLUSIVE"
    seen.append(con.isolation_level)
    con.execute("create table t (v int)")
    con.execute("insert into t values (1)")
    print(con.in_transaction)
    con.isolation_level = None   # (commits, here and now)
    print(con.in_transaction, con.isolation_level is None)
    con.rollback()
    print(rows(con.execute("select v from t")))
    con.isolation_level = "DEFERRED"
    seen.append(con.isolation_level)
    print(seen)
    con.close()
    try:
        con.isolation_level = None
    except sqlite3.ProgrammingError as e:
        print(e)


def parameters_that_use(cur: sqlite3.Cursor, how: int) -> Iterator[list[Any]]:
    yield [1]
    if how == 0:
        cur.execute("select 1")
    elif how == 1:
        cur.fetchone()
    elif how == 2:
        cur.close()
    else:
        cur.executescript("select 1")
    yield [2]


def recursion() -> None:
    con = sqlite3.connect(":memory:")
    con.execute("create table t (v int)")
    for how in range(4):
        cur = con.cursor()
        try:
            cur.executemany("insert into t values (?)", parameters_that_use(cur, how))
            print("no error")
        except sqlite3.ProgrammingError as e:
            print(e, cur.rowcount)
        print(rows(cur.execute("select count(*) from t")))


def first(con: sqlite3.Connection, sql: str) -> list[str]:
    """the first row of more, from a cursor that nothing holds afterwards"""
    return values_of(con.execute(sql).fetchone())


def dropped() -> None:
    # a cursor dropped in the middle of its rows holds up nothing
    a = sqlite3.connect("file:dropped_db?mode=memory&cache=shared", uri=True, timeout=0)
    b = sqlite3.connect("file:dropped_db?mode=memory&cache=shared", uri=True, timeout=0)
    for name in ("t", "u", "w"):
        a.execute(f"create table {name} (v int)")
        a.executemany(f"insert into {name} values (?)", [(1,), (2,), (3,)])
    a.commit()
    print(first(a, "select v from t"))
    a.execute("drop table t")
    print(first(b, "select v from u"))
    a.execute("insert into u values (4)")   # (another connection's)
    a.commit()
    print(first(a, "select v from w"))
    a.execute("vacuum")
    print(first(a, "select v from w"))
    a.executescript("drop table w; create table x (v int);")
    # one that is held does
    held = b.execute("select v from u")
    print(values_of(held.fetchone()))
    try:
        a.execute("drop table u")
        print("no error")
    except sqlite3.OperationalError as e:
        print("locked" in str(e))
    print(rows(held))
    a.execute("drop table u")
    a.close()
    b.close()


def transactions() -> None:
    con = sqlite3.connect(":memory:")
    con.executescript("create table n (v int); insert into n values (1); insert into n values (2);")
    print(con.in_transaction, rows(con.execute("select sum(v) from n")))
    with con:
        con.execute("insert into n values (10)")
    try:
        with con:
            con.execute("insert into n values (100)")
            raise ValueError("left")
    except ValueError as e:
        print(e, con.in_transaction)
    print(rows(con.execute("select sum(v) from n")))
    con.execute("insert into n values (1000)")
    con.executescript("select 1;")   # commits first
    con.rollback()
    print(rows(con.execute("select sum(v) from n")))
    try:
        con.executescript("insert into n values (5); nonsense; insert into n values (6);")
    except sqlite3.OperationalError as e:
        print(e)
    print(rows(con.execute("select sum(v) from n")))
    con.isolation_level = None
    con.execute("insert into n values (7)")
    print(con.in_transaction)
    con.execute("begin")
    con.execute("insert into n values (8)")
    print(con.in_transaction)
    con.rollback()
    print(rows(con.execute("select sum(v) from n")))
    con.isolation_level = "IMMEDIATE"
    con.execute("delete from n where v < 3")
    print(con.in_transaction, con.isolation_level, con.total_changes)
    con.close()
    con.close()
    try:
        con.execute("select 1")
    except sqlite3.ProgrammingError as e:
        print(e)
    try:
        sqlite3.connect("/no/such/directory/file.db")
    except sqlite3.OperationalError as e:
        print(e, e.sqlite_errorname)


def shared() -> None:
    # two connections to one database in memory: one waits for no lock (timeout=0)
    a = sqlite3.connect("file:shared_db?mode=memory&cache=shared", uri=True, timeout=0)
    b = sqlite3.connect("file:shared_db?mode=memory&cache=shared", uri=True, timeout=0)
    a.execute("create table s (v int)")
    a.commit()
    a.execute("insert into s values (1)")
    try:
        b.execute("insert into s values (2)")
        print("no error")
    except sqlite3.OperationalError as e:
        print(type(e).__name__, "locked" in str(e))
    a.commit()
    b.execute("insert into s values (2)")
    b.commit()
    print(rows(a.execute("select v from s order by v")))
    a.close()
    b.close()


def many() -> None:
    # statements past the cache's size, cursors left in the middle, connections not closed
    con = sqlite3.connect(":memory:", cached_statements=5)
    total = 0
    for i in range(400):
        cur = con.execute(f"select {i % 40} union all select 1000")
        row = cur.fetchone()
        if isinstance(row, tuple):
            v = row[0]
            if isinstance(v, int):
                total += v
    for _ in range(150):
        other = sqlite3.connect(":memory:")
        other.execute("create table z (a)")
        total += 1
    con.execute("create table big (id integer primary key, s text)")
    con.executemany("insert into big (s) values (?)", [("text " + str(i),) for i in range(3000)])
    print(total, rows(con.execute("select count(*), sum(length(s)), max(id) from big")))


def lengths(cursor: sqlite3.Cursor, row: tuple[Any, ...]) -> Any:
    return [len(row), cursor.rowcount]


def factories() -> None:
    con = sqlite3.connect(":memory:")
    before = con.cursor()
    con.row_factory = sqlite3.Row
    sql = "select 1 as id, 'one' as Name, null as rest union all select 2, 'two', x'00'"
    kept: list[sqlite3.Row] = []
    for row in con.execute(sql):
        if isinstance(row, sqlite3.Row):
            key, name = row["ID"], row["name"]
            if isinstance(key, int) and isinstance(name, str):
                print(key + 1, name.upper(), len(row), row.keys(), show(row[0]), show(row[-2]), [show(v) for v in row][:2])
            kept.append(row)
            missing: list[Any] = ["no such", 3, -4]
            for wrong in missing:
                try:
                    print(show(row[wrong]))
                except IndexError as e:
                    print(e)
    again = [row for row in con.execute(sql).fetchall() if isinstance(row, sqlite3.Row)]
    print(len(again), again[0] == kept[0], again[1] == kept[0], hash(again[0]) == hash(kept[0]))
    print(values_of(before.execute(sql).fetchone()))   # (made before the store)
    before.row_factory = lengths
    got = before.execute(sql).fetchone()
    if isinstance(got, list):
        print([show(v) for v in got])
    con.row_factory = lambda cursor, row: [row, "made"]
    for row in con.execute("select 5"):
        if isinstance(row, list):
            print(values_of(row[0]), show(row[1]))
    con.row_factory = None
    print(rows(con.execute("select 6")))


def main() -> None:
    con = sqlite3.connect(":memory:")
    values(con)
    parameters(con)
    cursors(con)
    errors(con)
    con.close()
    factories()
    nones()
    levels()
    recursion()
    dropped()
    transactions()
    shared()
    many()
    print(sqlite3.complete_statement("select 1;"), sqlite3.complete_statement("select 1"))
    print(sqlite3.apilevel, sqlite3.paramstyle, sqlite3.sqlite_version != "", sqlite3.SQLITE_CONSTRAINT_UNIQUE)


main()
