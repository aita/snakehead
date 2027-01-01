# snakehead: mode=python
"""Dynamic code's own objects shared by threads: sets, attributes made after __init__, dicts by methods,
and iterators that several threads step."""
import threading


class Thing:
    pass


SEEN = set()
OBJ = Thing()
TABLE = {}
KEYED = {}


def churn(n):
    total = 0
    for i in range(n):
        xs = [str(i), str(i + 1), str(i + 2)]
        total += len(xs[1])
    return total


def one_thread():
    bad = 0
    for i in range(60):
        SEEN.add("key-" + str(i))
        OBJ.b = "val-" + str(i)
        KEYED[(i, "k")] = ["v" + str(i)]
        churn(200)
        if OBJ.b != "val-" + str(i) or KEYED[(i, "k")] != ["v" + str(i)]:
            bad += 1
    print(bad, len(SEEN), sorted(SEEN)[:3], len(KEYED))


def change(who):
    for i in range(600):
        key = "s" + str(who) + "-" + str(i % 50)
        SEEN.add(key)
        TABLE[key] = [who, i]
        KEYED[(who + 100, i % 40)] = str(i)
        setattr(OBJ, "a" + str(who), [i, i])
        if i % 3 == 0:
            SEEN.discard(key)
            TABLE.pop(key, None)
            KEYED.pop((who + 100, i % 40), None)


def look(bad):
    for i in range(300):
        if "key-1" not in SEEN:
            bad.append("in")
        both = SEEN | {"extra"}
        if not (both >= {"key-2", "key-3"}) or len(both) < 61:
            bad.append("or")
        for who in (1, 2):
            pair = getattr(OBJ, "a" + str(who), [0, 0])
            if pair[0] != pair[1]:
                bad.append("attribute")
            v = TABLE.get("s" + str(who) + "-1", [who, 0])
            if v[0] != who:
                bad.append("table")
        if KEYED.get((5, "k")) != ["v5"]:
            bad.append("keyed")


NUMBERS = iter([str(i) for i in range(4000)])
COUNTED = enumerate([str(i) for i in range(2000)], 1 << 70)


def step(out):
    n = 0
    for x in NUMBERS:
        n += int(x) >= 0
    for i, x in COUNTED:
        n += i >= 1 << 70 and int(x) >= 0
    out.append(n > 0 or n == 0)


one_thread()
bad = []
out = []
ts = [threading.Thread(target=change, args=(1,)), threading.Thread(target=change, args=(2,))]
ts += [threading.Thread(target=look, args=(bad,)), threading.Thread(target=look, args=(bad,))]
ts += [threading.Thread(target=step, args=(out,)), threading.Thread(target=step, args=(out,))]
for t in ts:
    t.start()
for t in ts:
    t.join()
print(bad, out, len(SEEN) >= 60, OBJ.a1, OBJ.a2)
