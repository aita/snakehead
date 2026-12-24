# sqlite3 under threads: a connection for each beside threads that allocate, which may stop the world
# during a call; one connection that several share (check_same_thread=False); one that may not be; and a
# query without an end that another thread interrupts.
import sqlite3
import threading

lock = threading.Lock()
sums: list[int] = []
kept: list[list[str]] = []


def own(seed: int) -> None:
    con = sqlite3.connect(":memory:")
    con.execute("create table t (id integer primary key, v int, s text)")
    con.executemany("insert into t (v, s) values (?, ?)", [(i * seed, "text " + str(i)) for i in range(400)])
    total = 0
    for turn in range(5):
        for row in con.execute("select v, s from t where id % 5 = ? order by v desc", (turn,)):
            if isinstance(row, tuple):
                v = row[0]
                if isinstance(v, int):
                    total += v
        con.execute("select id from t").fetchone()   # (left in the middle of its rows)
    con.commit()
    con.close()
    with lock:
        sums.append(total)


def churn(rounds: int) -> None:
    for n in range(rounds):
        kept.append([str(n), str(n + 1)])
        if len(kept) > 50:
            kept.clear()


shared = sqlite3.connect(":memory:", check_same_thread=False, isolation_level=None)
shared.execute("create table c (who int, n int)")


def add(who: int) -> None:
    for n in range(100):
        shared.execute(f"insert into c values ({who}, ?)", (n,))
        # (a text of its own: CPython's threads share the statement of one text, and disturb each other)
        for row in shared.execute(f"select count(*) from c where who = {who}"):
            if isinstance(row, tuple):
                v = row[0]
                if not isinstance(v, int) or v != n + 1:
                    with lock:
                        sums.append(-1)


# (more texts than the cache holds, from several threads)
small = sqlite3.connect(":memory:", check_same_thread=False, isolation_level=None, cached_statements=2)


def texts(who: int) -> None:
    for n in range(300):
        for row in small.execute(f"select {n % 7} + {who} * 10"):
            if isinstance(row, tuple):
                v = row[0]
                if not isinstance(v, int) or v != n % 7 + who * 10:
                    with lock:
                        sums.append(-2)


strict = sqlite3.connect(":memory:")
said: list[str] = []


def refused() -> None:
    try:
        strict.execute("select 1")
    except sqlite3.ProgrammingError as e:
        said.append(str(e).split(".")[0])


endless = sqlite3.connect(":memory:", check_same_thread=False)
stopped = threading.Event()


def stop() -> None:
    while not stopped.wait(0.01):
        endless.interrupt()


threads = [threading.Thread(target=own, args=(s,)) for s in (1, 2, 3)] + [threading.Thread(target=churn, args=(20000,))]
threads += [threading.Thread(target=add, args=(n,)) for n in range(3)] + [threading.Thread(target=refused)]
threads += [threading.Thread(target=texts, args=(n,)) for n in range(3)]
threads.append(threading.Thread(target=stop))
for t in threads:
    t.start()
try:
    endless.execute("with recursive c(n) as (select 1 union all select n + 1 from c) select count(*) from c")
    print("it ended")
except sqlite3.OperationalError as e:
    print(e, e.sqlite_errorname)
stopped.set()
for t in threads:
    t.join()
print(sorted(sums), said)
for row in shared.execute("select who, count(*) = 100 from c group by who order by who"):
    if isinstance(row, tuple):
        print([v for v in row if isinstance(v, int)])
