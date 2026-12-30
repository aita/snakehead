# SPDX-License-Identifier: MIT
from collections import ChainMap, OrderedDict, defaultdict, deque
from typing import NamedTuple

from harness import run


class P(NamedTuple):
    x: int
    y: int


def deque_queue(n: int) -> int:
    d: deque[int] = deque()
    t = 0
    for i in range(n):
        d.append(i)
        d.append(i)
        t += d.popleft()
        if len(d) > 100:
            d.clear()
    return t % 1000


def deque_rotate(n: int) -> int:
    d = deque(range(1000))
    for i in range(n):
        d.rotate(3)
    return d[0]


def deque_maxlen(n: int) -> int:
    d: deque[int] = deque(maxlen=50)
    for i in range(n):
        d.append(i)
    return sum(d)


def deque_iter(n: int) -> int:
    d = deque(range(1000))
    t = 0
    for i in range(n):
        for x in d:
            t += x
    return t


def defaultdict_int(n: int) -> int:
    d: defaultdict[int, int] = defaultdict(int)
    for i in range(n):
        d[i * 7 % 1000] += 1
    return len(d)


def defaultdict_list(n: int) -> int:
    t = 0
    for _ in range(n):
        d: defaultdict[str, list[int]] = defaultdict(list)
        for i in range(100):
            d["k" + str(i % 10)].append(i)
        t += len(d)
    return t


def ordered_move(n: int) -> int:
    d: OrderedDict[int, int] = OrderedDict((i, i) for i in range(100))
    for i in range(n):
        d.move_to_end(i * 7 % 100)
    return next(iter(d))


def ordered_lru(n: int) -> int:
    d: OrderedDict[int, int] = OrderedDict()
    for i in range(n):
        d[i] = i
        if len(d) > 100:
            d.popitem(last=False)
    return len(d)


def named_new(n: int) -> int:
    t = 0
    for i in range(n):
        p = P(i, i + 1)
        t += p.x + p.y
    return t


def named_replace(n: int) -> int:
    p = P(1, 2)
    for i in range(n):
        p = p._replace(x=i)
    return p.x + p.y


def chain_map(n: int) -> int:
    c = ChainMap({"a": 1}, {"b": 2}, {"c": 3})
    t = 0
    for _ in range(n):
        t += c["c"] + c["a"]
    return t


run("deque.append/popleft", deque_queue)
run("deque.rotate(3)", deque_rotate)
run("deque(maxlen).append", deque_maxlen)
run("deque.iter /item", deque_iter, 1000)
run("defaultdict(int)+=", defaultdict_int)
run("defaultdict(list) /append", defaultdict_list, 100)
run("OrderedDict.move_to_end", ordered_move)
run("OrderedDict.lru", ordered_lru)
run("NamedTuple.new", named_new)
run("NamedTuple._replace", named_replace)
run("ChainMap.get", chain_map)
