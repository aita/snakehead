# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""sqlite3's create_function() and create_aggregate(): functions of the program's that SQLite calls while a statement
runs, what they raise, and a connection used in one."""
import gc
import sqlite3

con = sqlite3.connect(":memory:")
con.execute("create table t (a, b)")
con.executemany("insert into t values (?, ?)", [(1, "x"), (2, "yy"), (None, b"zzz"), (4.5, None)])
def show(f):
    try:
        print("ok", f())
    except BaseException as e:
        print(type(e).__name__, e)
def q(s, *p): return show(lambda: con.execute(s, p).fetchall())
con.create_function("typ", 1, lambda x: type(x).__name__)
q("select typ(a), typ(b) from t")
def many(*a): return len(a)
con.create_function("many", -1, many)
q("select many(), many(1), many(1,2,3)")
q("select typ()"); q("select typ(1,2)")
def bad(x): raise ValueError("no")
con.create_function("bad", 1, bad); q("select bad(a) from t")
def over(x): raise OverflowError("no")
con.create_function("over", 1, over); q("select over(1)")
def memo(x): raise MemoryError("no")
con.create_function("memo", 1, memo); q("select memo(1)")
def ki(x): raise KeyboardInterrupt
con.create_function("ki", 1, ki); q("select ki(1)")
def giver(v):
    return lambda: v
for v in (True, 2**63, 2**63-1, "é", "\ud800", b"\x00\x01", bytearray(b"ab"), 1.5, float("nan"), None, [1], "a\0b"):
    con.create_function("val", 0, giver(v)); q("select val(), typeof(val())")
con.create_function("val", 0, None); q("select val()")
con.create_function("det", 1, lambda x: x * 2, deterministic=True); q("select det(21)")
show(lambda: con.create_function("n" * 300, 1, bad))
class S:
    def __init__(self): self.n = 0; print("init")
    def step(self, *a): print("step", a); self.n += a[0] or 0
    def finalize(self): print("final"); return self.n
con.create_aggregate("tot", 1, S); q("select tot(a) from t"); q("select tot(a) from t where 0"); q("select tot(a), tot(a+1) from t group by a is null")
class I:
    def __init__(self): raise ValueError
    def step(self, x): pass
    def finalize(self): return 1
con.create_aggregate("ini", 1, I); q("select ini(a) from t")
class N: pass
con.create_aggregate("non", 1, N); q("select non(a) from t")
class NF:
    def step(self, x): pass
con.create_aggregate("nof", 1, NF); q("select nof(a) from t")
class St(S):
    def step(self, x): print("st", x); raise ValueError
con.create_aggregate("ste", 1, St); q("select ste(a) from t")
class F(S):
    def finalize(self): raise ValueError
con.create_aggregate("fin", 1, F); q("select fin(a) from t")
con.create_aggregate("fin", 1, None); q("select fin(a) from t")
def nested(x): return con.execute("select count(*) from t").fetchone()[0] + x
con.create_function("nested", 1, nested); q("select nested(a) from t where a = 1 or a = 2")
cur = con.cursor()
def rec(x):
    try: cur.execute("select 1")
    except Exception as e: print("inner", type(e).__name__, e)
    return 0
con.create_function("log", 1, lambda x: print("log", x)); con.executescript("select log(5); create trigger g after insert on t begin select log(new.a); end; insert into t values (9, 9);")
con.execute("insert into t values (10, 10)")
c = con.execute("select tot(a) from t group by a"); print(c.fetchone()); 
def redefine(x): 
    show(lambda: con.create_function("typ", 1, bad)); return 1

con.create_function("redefine", 1, redefine); q("select redefine(1)"); c.close()
con.close(); show(lambda: con.create_function("x", 1, bad)); show(lambda: con.create_aggregate("x", 1, S))

con = sqlite3.connect(":memory:")
con.execute("create table t (a)")
con.executemany("insert into t values (?)", [(i,) for i in range(20)])
kept = []


def busy(x):
    # (memory is made and collected in the middle of SQLite's call)
    kept.append([str(x) * 3 for _ in range(50)])
    if x % 5 == 0:
        gc.collect()
    return "v" + str(x)


con.create_function("busy", 1, busy)
rows = con.execute("select busy(a) || busy(a + 1) from t").fetchall()
print(rows[0], rows[-1], len(kept))


def adds(x):
    con.execute("insert into u values (?)", (x * 10,))
    return con.execute("select sum(b) from u").fetchone()[0]


con.execute("create table u (b)")
con.create_function("adds", 1, adds)
print(con.execute("select adds(a) from t where a < 4").fetchall())
print(con.execute("select count(*) from u").fetchone(), con.total_changes)


class Joined:
    def __init__(self):
        self.parts = []

    def step(self, x):
        self.parts.append(str(x))

    def finalize(self):
        inner = con.execute("select max(a) from t").fetchone()[0]
        return ",".join(self.parts) + "/" + str(inner)


con.create_aggregate("joined", 1, Joined)
print(con.execute("select a % 3, joined(a) from t group by a % 3").fetchall())
other = sqlite3.connect(":memory:")
other.create_function("deep", 1, lambda x: con.execute("select busy(?)", (x,)).fetchone()[0])
print(other.execute("select deep(7)").fetchone())
other.close()
with con:
    con.execute("update t set a = busy(a) where a = 3")
print(con.execute("select a from t where a = 'v3'").fetchall())
con.close()
