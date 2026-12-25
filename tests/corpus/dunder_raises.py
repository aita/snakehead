# SPDX-License-Identifier: MIT
# Each operation of the runtime's that calls methods of the program's, run once for each such call, which raises:
# no exception is lost, none comes late, and nothing after it runs. Each stands in a function of its own, in a try
# for another class: what the compiler thinks an operation can raise is tested too.
import bisect
import functools
import heapq
import itertools
from collections import Counter, OrderedDict, defaultdict, deque
from collections.abc import Callable
from dataclasses import dataclass


class Stop(Exception):
    pass


left = 0
fired = 0


def tick() -> None:
    global left, fired
    if fired > 0:
        print("a call after the exception")
    if left > 0:
        left -= 1
        if left == 0:
            fired += 1
            raise Stop


@functools.total_ordering
class Q:
    def __init__(self, n: int) -> None:
        self.n = n

    def __eq__(self, o: object) -> bool:
        tick()
        return isinstance(o, Q) and o.n == self.n

    def __hash__(self) -> int:
        tick()
        return self.n % 4

    def __lt__(self, o: "Q") -> bool:
        tick()
        return self.n < o.n

    def __repr__(self) -> str:
        tick()
        return f"Q({self.n})"

    def __str__(self) -> str:
        tick()
        return f"q{self.n}"

    def __format__(self, spec: str) -> str:
        tick()
        return f"<{self.n}{spec}>"

    def __bool__(self) -> bool:
        tick()
        return self.n % 2 == 1

    def __len__(self) -> int:
        tick()
        return self.n

    def __getitem__(self, i: int) -> int:
        tick()
        return i

    def __setitem__(self, i: int, v: int) -> None:
        tick()

    def __index__(self) -> int:
        tick()
        return self.n

    def __add__(self, o: "Q") -> "Q":
        tick()
        return Q(self.n + o.n)

    def __neg__(self) -> "Q":
        tick()
        return Q(-self.n)

    def __enter__(self) -> "Q":
        tick()
        return self

    def __exit__(self, *a: object) -> None:
        tick()


class Walk:
    def __init__(self, n: int) -> None:
        self.n = n

    def __iter__(self) -> "Walk":
        tick()
        return self

    def __next__(self) -> int:
        tick()
        if self.n == 0:
            raise StopIteration
        self.n -= 1
        return self.n


@dataclass(order=True, unsafe_hash=True)
class Box:
    q: Q
    n: int


class World:
    def __init__(self) -> None:
        self.q = Q(5)
        self.xs = [Q(3), Q(1), Q(2)]
        self.s = {Q(1), Q(2), Q(3)}
        self.d = {Q(1): Q(1), Q(2): Q(2), Q(3): Q(3)}
        self.di = {Q(1): 1, Q(2): 2}
        self.ds = {Q(1): {Q(1)}}
        self.tuples = [(1, Q(3)), (1, Q(1)), (0, Q(2))]
        self.ns = [1]
        self.dq = deque([Q(1), Q(2)])
        self.dd: defaultdict[Q, list[int]] = defaultdict(list)
        self.od: OrderedDict[Q, int] = OrderedDict()
        self.od[Q(1)] = 0
        self.od[Q(2)] = 0


def one() -> int:
    return 1


def maybe(q: Q) -> Q | None:
    return q


def either(q: Q) -> Q | int:
    return q


def with_(q: Q) -> None:
    with q as r:
        print(r.n)


@functools.lru_cache
def cached(q: Q) -> int:
    return q.n


def op0(w: World) -> None:
    d = w.d
    try:
        print(d[Q(1)].n)
    except RecursionError:
        print("another class")


def op1(w: World) -> None:
    q = w.q
    d = w.d
    try:
        d[Q(1)] = q
    except RecursionError:
        print("another class")


def op2(w: World) -> None:
    q = w.q
    d = w.d
    try:
        d[Q(9)] = q
    except RecursionError:
        print("another class")


def op3(w: World) -> None:
    d = w.d
    try:
        del d[Q(1)]
    except RecursionError:
        print("another class")


def op4(w: World) -> None:
    d = w.d
    try:
        print(d.get(Q(1)) is None)
    except RecursionError:
        print("another class")


def op5(w: World) -> None:
    q = w.q
    d = w.d
    try:
        d.get(Q(9), q)
    except RecursionError:
        print("another class")


def op6(w: World) -> None:
    d = w.d
    try:
        d.pop(Q(1))
    except RecursionError:
        print("another class")


def op7(w: World) -> None:
    q = w.q
    d = w.d
    try:
        d.pop(Q(9), q)
    except RecursionError:
        print("another class")


def op8(w: World) -> None:
    q = w.q
    d = w.d
    try:
        d.setdefault(Q(9), q)
    except RecursionError:
        print("another class")


def op9(w: World) -> None:
    d = w.d
    try:
        print(Q(1) in d)
    except RecursionError:
        print("another class")


def op10(w: World) -> None:
    d = w.d
    try:
        print(Q(9) not in d)
    except RecursionError:
        print("another class")


def op11(w: World) -> None:
    q = w.q
    d = w.d
    try:
        d.update({Q(1): q, Q(7): q})
    except RecursionError:
        print("another class")


def op12(w: World) -> None:
    q = w.q
    d = w.d
    try:
        d |= {Q(1): q, Q(7): q}
    except RecursionError:
        print("another class")


def op13(w: World) -> None:
    q = w.q
    d = w.d
    try:
        print(len(d | {Q(1): q, Q(7): q}))
    except RecursionError:
        print("another class")


def op14(w: World) -> None:
    q = w.q
    d = w.d
    try:
        print(d == {Q(1): q, Q(2): q, Q(3): q})
    except RecursionError:
        print("another class")


def op15(w: World) -> None:
    q = w.q
    d = w.d
    try:
        print(d != {Q(1): q, Q(2): q, Q(3): q})
    except RecursionError:
        print("another class")


def op16(w: World) -> None:
    d = w.d
    try:
        print(len(dict(d)))
    except RecursionError:
        print("another class")


def op17(w: World) -> None:
    try:
        print(len({Q(1): 1, Q(2): 2, Q(1): 3}))
    except RecursionError:
        print("another class")


def op18(w: World) -> None:
    xs = w.xs
    try:
        print(len({x: 1 for x in xs}))
    except RecursionError:
        print("another class")


def op19(w: World) -> None:
    di = w.di
    try:
        di[Q(1)] += 1
    except RecursionError:
        print("another class")


def op20(w: World) -> None:
    di = w.di
    try:
        di[Q(1)] += one()
    except RecursionError:
        print("another class")


def op21(w: World) -> None:
    ds = w.ds
    try:
        ds[Q(1)] |= {Q(4), Q(1)}
    except RecursionError:
        print("another class")


def op22(w: World) -> None:
    q = w.q
    d = w.d
    try:
        print(len(d.keys() & {Q(1): q}.keys()))
    except RecursionError:
        print("another class")


def op23(w: World) -> None:
    q = w.q
    d = w.d
    try:
        print(len(d.keys() | {Q(1): q}.keys()))
    except RecursionError:
        print("another class")


def op24(w: World) -> None:
    q = w.q
    d = w.d
    try:
        print(len(d.keys() - {Q(1): q}.keys()))
    except RecursionError:
        print("another class")


def op25(w: World) -> None:
    d = w.d
    try:
        print(Q(1) in d.keys())
    except RecursionError:
        print("another class")


def op26(w: World) -> None:
    d = w.d
    try:
        print(Q(3) in d.values())
    except RecursionError:
        print("another class")


def op27(w: World) -> None:
    d = w.d
    try:
        print((Q(1), Q(3)) in d.items())
    except RecursionError:
        print("another class")


def op28(w: World) -> None:
    s = w.s
    try:
        s.add(Q(9))
    except RecursionError:
        print("another class")


def op29(w: World) -> None:
    s = w.s
    try:
        s.add(Q(1))
    except RecursionError:
        print("another class")


def op30(w: World) -> None:
    s = w.s
    try:
        s.remove(Q(1))
    except RecursionError:
        print("another class")


def op31(w: World) -> None:
    s = w.s
    try:
        s.discard(Q(9))
    except RecursionError:
        print("another class")


def op32(w: World) -> None:
    s = w.s
    try:
        print(Q(1) in s)
    except RecursionError:
        print("another class")


def op33(w: World) -> None:
    s = w.s
    try:
        s |= {Q(1), Q(8)}
    except RecursionError:
        print("another class")


def op34(w: World) -> None:
    s = w.s
    try:
        s &= {Q(1), Q(8)}
    except RecursionError:
        print("another class")


def op35(w: World) -> None:
    s = w.s
    try:
        s -= {Q(1), Q(8)}
    except RecursionError:
        print("another class")


def op36(w: World) -> None:
    s = w.s
    try:
        s ^= {Q(1), Q(8)}
    except RecursionError:
        print("another class")


def op37(w: World) -> None:
    s = w.s
    try:
        print(len(s | {Q(1), Q(8)}))
    except RecursionError:
        print("another class")


def op38(w: World) -> None:
    s = w.s
    try:
        print(len(s & {Q(1), Q(8)}))
    except RecursionError:
        print("another class")


def op39(w: World) -> None:
    s = w.s
    try:
        print(len(s - {Q(1), Q(8)}))
    except RecursionError:
        print("another class")


def op40(w: World) -> None:
    s = w.s
    try:
        print(len(s ^ {Q(1), Q(8)}))
    except RecursionError:
        print("another class")


def op41(w: World) -> None:
    s = w.s
    try:
        print(s == {Q(1), Q(2), Q(3)})
    except RecursionError:
        print("another class")


def op42(w: World) -> None:
    xs = w.xs
    try:
        print(len(set(xs)))
    except RecursionError:
        print("another class")


def op43(w: World) -> None:
    xs = w.xs
    try:
        print(len(frozenset(xs)))
    except RecursionError:
        print("another class")


def op44(w: World) -> None:
    try:
        print(len({Q(1), Q(2), Q(1)}))
    except RecursionError:
        print("another class")


def op45(w: World) -> None:
    xs = w.xs
    try:
        print(len({x for x in xs}))
    except RecursionError:
        print("another class")


def op46(w: World) -> None:
    xs = w.xs
    try:
        print({frozenset(xs): 1}[frozenset(xs)])
    except RecursionError:
        print("another class")


def op47(w: World) -> None:
    q = w.q
    try:
        print(hash(q))
    except RecursionError:
        print("another class")


def op48(w: World) -> None:
    xs = w.xs
    try:
        print(xs == [Q(3), Q(1), Q(2)])
    except RecursionError:
        print("another class")


def op49(w: World) -> None:
    xs = w.xs
    try:
        print(xs != [Q(3), Q(1), Q(2)])
    except RecursionError:
        print("another class")


def op50(w: World) -> None:
    xs = w.xs
    try:
        print(Q(2) in xs)
    except RecursionError:
        print("another class")


def op51(w: World) -> None:
    xs = w.xs
    try:
        print(xs.index(Q(2)))
    except RecursionError:
        print("another class")


def op52(w: World) -> None:
    xs = w.xs
    try:
        print(xs.count(Q(2)))
    except RecursionError:
        print("another class")


def op53(w: World) -> None:
    xs = w.xs
    try:
        xs.remove(Q(2))
    except RecursionError:
        print("another class")


def op54(w: World) -> None:
    xs = w.xs
    try:
        xs.sort()
    except RecursionError:
        print("another class")


def op55(w: World) -> None:
    xs = w.xs
    try:
        xs.sort(reverse=True)
    except RecursionError:
        print("another class")


def op56(w: World) -> None:
    q = w.q
    xs = w.xs
    try:
        xs.sort(key=lambda x: x.n + (1 if x == q else 0))
    except RecursionError:
        print("another class")


def op57(w: World) -> None:
    xs = w.xs
    try:
        print(len(sorted(xs)))
    except RecursionError:
        print("another class")


def op58(w: World) -> None:
    xs = w.xs
    try:
        print(min(xs).n)
    except RecursionError:
        print("another class")


def op59(w: World) -> None:
    xs = w.xs
    try:
        print(max(xs).n)
    except RecursionError:
        print("another class")


def op60(w: World) -> None:
    xs = w.xs
    try:
        print(min(xs[0], xs[1]).n)
    except RecursionError:
        print("another class")


def op61(w: World) -> None:
    xs = w.xs
    try:
        print(max(xs, key=lambda x: hash(x)).n)
    except RecursionError:
        print("another class")


def op62(w: World) -> None:
    q = w.q
    try:
        print(q == Q(5))
    except RecursionError:
        print("another class")


def op63(w: World) -> None:
    q = w.q
    try:
        print(q != Q(5))
    except RecursionError:
        print("another class")


def op64(w: World) -> None:
    q = w.q
    try:
        print(q < Q(6))
    except RecursionError:
        print("another class")


def op65(w: World) -> None:
    q = w.q
    try:
        print(q > Q(6))
    except RecursionError:
        print("another class")


def op66(w: World) -> None:
    q = w.q
    try:
        print(q <= Q(6))
    except RecursionError:
        print("another class")


def op67(w: World) -> None:
    q = w.q
    try:
        print((1, q) == (1, Q(5)))
    except RecursionError:
        print("another class")


def op68(w: World) -> None:
    q = w.q
    try:
        print(Box(q, 1) == Box(Q(5), 1))
    except RecursionError:
        print("another class")


def op69(w: World) -> None:
    q = w.q
    try:
        print({Box(q, 1): 1}[Box(Q(5), 1)])
    except RecursionError:
        print("another class")


def op70(w: World) -> None:
    q = w.q
    try:
        print(q)
    except RecursionError:
        print("another class")


def op71(w: World) -> None:
    xs = w.xs
    try:
        print(xs)
    except RecursionError:
        print("another class")


def op72(w: World) -> None:
    d = w.d
    try:
        print(d)
    except RecursionError:
        print("another class")


def op73(w: World) -> None:
    q = w.q
    try:
        print((q, 1))
    except RecursionError:
        print("another class")


def op74(w: World) -> None:
    q = w.q
    try:
        print(Box(q, 1))
    except RecursionError:
        print("another class")


def op75(w: World) -> None:
    q = w.q
    try:
        print(len(str(q)))
    except RecursionError:
        print("another class")


def op76(w: World) -> None:
    q = w.q
    try:
        print(len(repr(q)))
    except RecursionError:
        print("another class")


def op77(w: World) -> None:
    xs = w.xs
    try:
        print(len(str(xs)))
    except RecursionError:
        print("another class")


def op78(w: World) -> None:
    q = w.q
    try:
        print(len(str(Box(q, 1))))
    except RecursionError:
        print("another class")


def op79(w: World) -> None:
    q = w.q
    try:
        print(len(f"{q}"))
    except RecursionError:
        print("another class")


def op80(w: World) -> None:
    q = w.q
    xs = w.xs
    try:
        print(len(f"{q!r} {xs}"))
    except RecursionError:
        print("another class")


def op81(w: World) -> None:
    q = w.q
    try:
        print(len(f"{q:>4}"))
    except RecursionError:
        print("another class")


def op82(w: World) -> None:
    q = w.q
    try:
        print(len(f"{Box(q, 1)}"))
    except RecursionError:
        print("another class")


def op83(w: World) -> None:
    q = w.q
    try:
        print(len(format(q, "x")))
    except RecursionError:
        print("another class")


def op84(w: World) -> None:
    q = w.q
    try:
        print(len("%s %r" % (q, q)))
    except RecursionError:
        print("another class")


def op85(w: World) -> None:
    q = w.q
    xs = w.xs
    try:
        print(len("{} {!r}".format(q, xs)))
    except RecursionError:
        print("another class")


def op86(w: World) -> None:
    q = w.q
    try:
        print(len(str(ValueError(q))))
    except RecursionError:
        print("another class")


def op87(w: World) -> None:
    q = w.q
    try:
        print(len(repr(ValueError(q, 1))))
    except RecursionError:
        print("another class")


def op88(w: World) -> None:
    xs = w.xs
    try:
        print(len(", ".join([str(x) for x in xs])))
    except RecursionError:
        print("another class")


def op89(w: World) -> None:
    try:
        print(sum([x for x in Walk(3)]))
    except RecursionError:
        print("another class")


def op90(w: World) -> None:
    try:
        print(len(list(Walk(3))))
    except RecursionError:
        print("another class")


def op91(w: World) -> None:
    try:
        print(len(tuple(Walk(3))))
    except RecursionError:
        print("another class")


def op92(w: World) -> None:
    try:
        print(sum(Walk(3)))
    except RecursionError:
        print("another class")


def op93(w: World) -> None:
    try:
        print(any(x > 5 for x in Walk(3)))
    except RecursionError:
        print("another class")


def op94(w: World) -> None:
    try:
        print(len([a for a, b in zip(Walk(3), Walk(3))]))
    except RecursionError:
        print("another class")


def op95(w: World) -> None:
    try:
        print(len([a for a, b in enumerate(Walk(3))]))
    except RecursionError:
        print("another class")


def op96(w: World) -> None:
    try:
        print(7 in list(Walk(3)))
    except RecursionError:
        print("another class")


def op97(w: World) -> None:
    try:
        print(len([0, *Walk(3), 1]))
    except RecursionError:
        print("another class")


def op98(w: World) -> None:
    try:
        print(len(set(Walk(3))))
    except RecursionError:
        print("another class")


def op99(w: World) -> None:
    try:
        print(",".join(str(x) for x in Walk(3)))
    except RecursionError:
        print("another class")


def op100(w: World) -> None:
    try:
        print(sorted(Walk(3)))
    except RecursionError:
        print("another class")


def op101(w: World) -> None:
    try:
        print(min(Walk(3)))
    except RecursionError:
        print("another class")


def op102(w: World) -> None:
    q = w.q
    try:
        print(bool(q))
    except RecursionError:
        print("another class")


def op103(w: World) -> None:
    q = w.q
    try:
        print(1 if q else 2)
    except RecursionError:
        print("another class")


def op104(w: World) -> None:
    q = w.q
    try:
        print(not q)
    except RecursionError:
        print("another class")


def op105(w: World) -> None:
    try:
        c = 0
    except RecursionError:
        print("another class")


def op106(w: World) -> None:
    q = w.q
    xs = w.xs
    try:
        print(any(x == q for x in xs))
    except RecursionError:
        print("another class")


def op107(w: World) -> None:
    xs = w.xs
    try:
        print(len([x for x in xs if x]))
    except RecursionError:
        print("another class")


def op108(w: World) -> None:
    q = w.q
    try:
        print(len(q))
    except RecursionError:
        print("another class")


def op109(w: World) -> None:
    q = w.q
    try:
        print(q[1])
    except RecursionError:
        print("another class")


def op110(w: World) -> None:
    q = w.q
    try:
        q[1] = 2
    except RecursionError:
        print("another class")


def op111(w: World) -> None:
    q = w.q
    try:
        print((q + q).n)
    except RecursionError:
        print("another class")


def op112(w: World) -> None:
    q = w.q
    try:
        q += q
        print(q.n)
    except RecursionError:
        print("another class")


def op113(w: World) -> None:
    q = w.q
    try:
        print((-q).n)
    except RecursionError:
        print("another class")


def op114(w: World) -> None:
    q = w.q
    try:
        with_(q)
    except RecursionError:
        print("another class")


def op115(w: World) -> None:
    dq = w.dq
    try:
        dq.remove(Q(2))
    except RecursionError:
        print("another class")


def op116(w: World) -> None:
    dq = w.dq
    try:
        print(dq.index(Q(2)))
    except RecursionError:
        print("another class")


def op117(w: World) -> None:
    dq = w.dq
    try:
        print(dq.count(Q(2)))
    except RecursionError:
        print("another class")


def op118(w: World) -> None:
    xs = w.xs
    try:
        print(Counter(xs)[Q(1)])
    except RecursionError:
        print("another class")


def op119(w: World) -> None:
    dd = w.dd
    try:
        dd[Q(1)].append(1)
        print(len(dd))
    except RecursionError:
        print("another class")


def op120(w: World) -> None:
    od = w.od
    try:
        od.move_to_end(Q(1))
        print(len(od))
    except RecursionError:
        print("another class")


def op121(w: World) -> None:
    sorted_xs = [Q(1), Q(5), Q(9)]
    q = w.q
    try:
        print(bisect.bisect_left(sorted_xs, q))
    except RecursionError:
        print("another class")


def op122(w: World) -> None:
    sorted_xs = [Q(1), Q(5), Q(9)]
    q = w.q
    try:
        bisect.insort(sorted_xs, q)
        print(len(sorted_xs))
    except RecursionError:
        print("another class")


def op123(w: World) -> None:
    q = w.q
    xs = w.xs
    try:
        heapq.heappush(xs, q)
        print(len(xs))
    except RecursionError:
        print("another class")


def op124(w: World) -> None:
    xs = w.xs
    try:
        heapq.heapify(xs)
        print(len(xs))
    except RecursionError:
        print("another class")


def op125(w: World) -> None:
    q = w.q
    try:
        print(cached(q))
    except RecursionError:
        print("another class")


def op126(w: World) -> None:
    xs = w.xs
    try:
        print(functools.reduce(lambda a, b: a + b, xs).n)
    except RecursionError:
        print("another class")


def op127(w: World) -> None:
    try:
        w.s |= {Q(1), Q(8)}
    except RecursionError:
        print("another class")


def op128(w: World) -> None:
    q = w.q
    try:
        w.d |= {Q(1): q}
    except RecursionError:
        print("another class")


OPS: list[tuple[str, Callable[[World], None]]] = [
    ("d[q]", op0),
    ("d[q]=", op1),
    ("d[q]= new", op2),
    ("del d[q]", op3),
    ("d.get", op4),
    ("d.get or", op5),
    ("d.pop", op6),
    ("d.pop or", op7),
    ("d.setdefault", op8),
    ("q in d", op9),
    ("q not in d", op10),
    ("d.update", op11),
    ("d |=", op12),
    ("dict or", op13),
    ("d == e", op14),
    ("d != e", op15),
    ("dict(d)", op16),
    ("dict display", op17),
    ("dict comprehension", op18),
    ("di +=", op19),
    ("di += f", op20),
    ("ds |=", op21),
    ("keys &", op22),
    ("keys or", op23),
    ("keys -", op24),
    ("q in keys", op25),
    ("q in values", op26),
    ("item in items", op27),
    ("set.add", op28),
    ("set.add old", op29),
    ("set.remove", op30),
    ("set.discard", op31),
    ("q in s", op32),
    ("s |=", op33),
    ("s &=", op34),
    ("s -=", op35),
    ("s ^=", op36),
    ("s or t", op37),
    ("s & t", op38),
    ("s - t", op39),
    ("s ^ t", op40),
    ("s == t", op41),
    ("set(list)", op42),
    ("frozenset(list)", op43),
    ("set display", op44),
    ("set comprehension", op45),
    ("frozenset key", op46),
    ("hash", op47),
    ("list ==", op48),
    ("list !=", op49),
    ("q in list", op50),
    ("list.index", op51),
    ("list.count", op52),
    ("list.remove", op53),
    ("list.sort", op54),
    ("list.sort reverse", op55),
    ("sort by key", op56),
    ("sorted", op57),
    ("min", op58),
    ("max", op59),
    ("min of two", op60),
    ("max key", op61),
    ("q ==", op62),
    ("q !=", op63),
    ("q <", op64),
    ("q >", op65),
    ("q <=", op66),
    ("tuple ==", op67),
    ("box ==", op68),
    ("box key", op69),
    ("print(q)", op70),
    ("print(list)", op71),
    ("print(dict)", op72),
    ("print(tuple)", op73),
    ("print(box)", op74),
    ("str(q)", op75),
    ("repr(q)", op76),
    ("str(list)", op77),
    ("str(box)", op78),
    ("f-string", op79),
    ("f-string repr", op80),
    ("f-string spec", op81),
    ("f-string box", op82),
    ("format()", op83),
    ("% s", op84),
    (".format", op85),
    ("exception text", op86),
    ("exception repr", op87),
    ("join", op88),
    ("for over", op89),
    ("list(iter)", op90),
    ("tuple(iter)", op91),
    ("sum(iter)", op92),
    ("any(iter)", op93),
    ("zip(iter)", op94),
    ("enumerate(iter)", op95),
    ("in iter", op96),
    ("star iter", op97),
    ("set(iter)", op98),
    ("join iter", op99),
    ("sorted(iter)", op100),
    ("min(iter)", op101),
    ("bool", op102),
    ("if q", op103),
    ("not q", op104),
    ("while q", op105),
    ("any(list)", op106),
    ("filter", op107),
    ("len", op108),
    ("q[i]", op109),
    ("q[i] =", op110),
    ("q + q", op111),
    ("q +=", op112),
    ("-q", op113),
    ("with q", op114),
    ("deque.remove", op115),
    ("deque.index", op116),
    ("deque.count", op117),
    ("Counter", op118),
    ("defaultdict", op119),
    ("OrderedDict", op120),
    ("bisect", op121),
    ("insort", op122),
    ("heappush", op123),
    ("heapify", op124),
    ("lru_cache", op125),
    ("reduce", op126),
    ("w.s |=", op127),
    ("w.d |=", op128),
]


def main() -> None:
    global left, fired
    for name, op in OPS:
        print("--", name)
        k = 1
        while True:
            fired = 0
            w = World()
            left = k
            raised = False
            try:
                op(w)
            except Stop:
                raised = True
            left = 0
            if raised != (fired == 1):
                print("LOST at call", k)
            if fired == 0:
                break
            k += 1


main()
