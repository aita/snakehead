# SPDX-License-Identifier: MIT
"""fractions, statistics, ipaddress, calendar, queue, threading, graphlib, contextlib, dataclasses, enum, traceback, sqlite3."""

import calendar
import colorsys
import contextlib
import dataclasses
import graphlib
import ipaddress
import queue
import sqlite3
import statistics
import threading
from collections.abc import Iterator
from enum import Enum, Flag, IntEnum
from fractions import Fraction

from harness import run

DATA = [i * 7919 % 10007 / 7 for i in range(1000)]


class Color(Enum):
    RED = 1
    GREEN = 2


class Level(IntEnum):
    LOW = 1
    HIGH = 2


class Perm(Flag):
    R = 1
    W = 2
    X = 4


@dataclasses.dataclass(order=True)
class Item:
    rank: int
    name: str = "x"


@dataclasses.dataclass(frozen=True)
class Key:
    a: int
    b: str


@contextlib.contextmanager
def entered(x: int) -> Iterator[int]:
    yield x


def double(x: int) -> int:
    return 2 * x


def fraction(n: int) -> int:
    t = 0
    f = Fraction(0)
    for i in range(n):
        f = f + Fraction(1, i % 9 + 1) * Fraction(2, 3)
        if f > 100:
            f = Fraction(0)
        t += f.numerator % 7
    return t


def fraction_str(n: int) -> int:
    t = 0
    for i in range(n):
        t += Fraction("3/7").denominator
    return t


def statistics_quantiles_1000(n: int) -> int:
    t = 0
    for i in range(n):
        t += int(statistics.quantiles(DATA)[1])
    return t


def statistics_correlation_1000(n: int) -> int:
    t = 0
    back = DATA[::-1]
    for i in range(n):
        t += int(statistics.correlation(DATA, back) * 10)
    return t


def statistics_mode_1000(n: int) -> int:
    t = 0
    xs = [int(x) % 50 for x in DATA]
    for i in range(n):
        t += int(statistics.mode(xs))
    return t


def ip_address(n: int) -> int:
    t = 0
    for i in range(n):
        t += ipaddress.IPv4Address(f"10.0.{i % 256}.1").packed[2]
    return t


def ipv6_str(n: int) -> int:
    t = 0
    for i in range(n):
        t += len(str(ipaddress.IPv6Address("2001:db8::" + str(i % 9))))
    return t


def calendar_monthrange(n: int) -> int:
    t = 0
    for i in range(n):
        t += calendar.monthrange(2000 + i % 30, i % 12 + 1)[1]
    return t


def calendar_month(n: int) -> int:
    t = 0
    for i in range(n):
        t += len(calendar.month(2024, i % 12 + 1))
    return t


def run_colorsys(n: int) -> int:
    t = 0
    for i in range(n):
        t += int(colorsys.rgb_to_hsv(0.1, i % 7 / 7, 0.5)[0] * 10)
    return t


def queue_put_get(n: int) -> int:
    t = 0
    q: queue.Queue[int] = queue.Queue()
    for i in range(n):
        q.put(i)
        t += q.get()
    return t




def lock_with(n: int) -> int:
    t = 0
    lock = threading.Lock()
    for i in range(n):
        with lock:
            t += 1
    return t


def thread_start_join(n: int) -> int:
    t = 0
    for i in range(n):
        x = threading.Thread(target=double, args=(i,))
        x.start()
        x.join()
        t += 1
    return t


def graphlib_100(n: int) -> int:
    t = 0
    g = {k: [k // 2, k // 3] for k in range(1, 100)}
    for i in range(n):
        t += len(list(graphlib.TopologicalSorter(g).static_order()))
    return t


def contextmanager(n: int) -> int:
    t = 0
    for i in range(n):
        with entered(i % 3) as x:
            t += x
    return t


def contextlib_suppress(n: int) -> int:
    t = 0
    for i in range(n):
        with contextlib.suppress(KeyError):
            t += 1
    return t


def dataclass_new_eq(n: int) -> int:
    t = 0
    for i in range(n):
        t += Item(i % 5) == Item(3)
    return t


def dataclass_order_sort_100(n: int) -> int:
    t = 0
    xs = [Item(k * 37 % 101) for k in range(100)]
    for i in range(n):
        t += sorted(xs)[3].rank
    return t


def dataclass_frozen_hash(n: int) -> int:
    held = {Key(3, "k")}
    t = 0
    for i in range(n):
        t += Key(i % 5, "k") in held
    return t


def dataclasses_replace(n: int) -> int:
    t = 0
    it = Item(1)
    for i in range(n):
        t += dataclasses.replace(it, rank=i % 5).rank
    return t


def dataclasses_astuple(n: int) -> int:
    t = 0
    it = Item(1)
    for i in range(n):
        t += dataclasses.astuple(it)[0]
    return t


def enum_name_value(n: int) -> int:
    t = 0
    for i in range(n):
        t += len(Color(i % 2 + 1).name) + Color["RED"].value
    return t


def for_m_in_enum(n: int) -> int:
    t = 0
    for i in range(n):
        for m in Color:
            t += m.value
    return t


def intenum(n: int) -> int:
    t = 0
    for i in range(n):
        t += Level.LOW < Level(i % 2 + 1)
    return t


def flag_____in(n: int) -> int:
    t = 0
    for i in range(n):
        p = Perm.R | Perm.W
        t += (Perm.R in p) + (Perm.X in p)
    return t




def sqlite3_insert_select_100(n: int) -> int:
    t = 0
    rows = [(k, str(k)) for k in range(100)]
    for i in range(n):
        db = sqlite3.connect(":memory:")
        db.execute("create table t (a integer, b text)")
        db.executemany("insert into t values (?, ?)", rows)
        t += len(db.execute("select a, b from t where a > 10").fetchall())
        db.close()
    return t


run("Fraction +*", fraction)
run("Fraction(str)", fraction_str)
run("statistics.quantiles 1000", statistics_quantiles_1000)
run("statistics.correlation 1000", statistics_correlation_1000)
run("statistics.mode 1000", statistics_mode_1000)
run("ip_address", ip_address)
run("IPv6 str", ipv6_str)
run("calendar.monthrange", calendar_monthrange)
run("calendar.month", calendar_month)
run("colorsys", run_colorsys)
run("queue.put+get", queue_put_get)
run("Lock with", lock_with)
run("Thread start+join", thread_start_join)
run("graphlib 100", graphlib_100)
run("contextmanager", contextmanager)
run("contextlib.suppress", contextlib_suppress)
run("dataclass new+eq", dataclass_new_eq)
run("dataclass order sort 100", dataclass_order_sort_100)
run("dataclass frozen hash", dataclass_frozen_hash)
run("dataclasses.replace", dataclasses_replace)
run("dataclasses.astuple", dataclasses_astuple)
run("Enum name+value+[]", enum_name_value)
run("for m in Enum", for_m_in_enum)
run("IntEnum <", intenum)
run("Flag | & in", flag_____in)
run("sqlite3 insert+select 100", sqlite3_insert_select_100)
