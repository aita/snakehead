# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Sets in dynamic code: CPython's table, so CPython's order (docs/design/microcontroller.md 9.8).
def main():
    s = {1, 2, 3}
    s.add(4)
    s.discard(1)
    print(s, 2 in s, len(s), sorted(s))
    t = set([3, 4, 5])
    print(sorted(s & t), sorted(s | t), sorted(s - t), sorted(s ^ t))
    u = {x % 3 for x in range(10)}
    print(sorted(u), set() == set(), {1, 2} <= {1, 2, 3})
    w = set("hello")
    print(sorted(w), len(w))
    try:
        s.remove(99)
    except KeyError as e:
        print("KE", e)
main()
def order():
    s = {5, 3, 17, 9, 33, 1, 100, -1, -7}
    print(s)
    s.discard(17)
    s.add(25)
    print(s, s.pop(), s)
    print({x * 7 for x in range(20)}, set([1.5, 2.5, 0.1]), {(1, 2), (3, 4), (0, 0)})
    print({1, 2, 3} | {40, 9}, {1, 2, 3, 4, 5} & {5, 3, 9}, {1, 2, 3, 4, 5} - {2}, {1, 2, 3} ^ {3, 4, 99})
    big = set()
    for i in range(0, 300, 7):
        big.add(i * 13 % 101)
    print(big)
    for i in range(0, 300, 3):
        big.discard(i % 101)
    print(big, len(big))
    a = set(range(30))
    print(a - {1, 2}, a.difference(range(25)), {100, 200}.union([7, 8], (9,)))
    print(hash(None), hash(-1), hash(1.5), hash((1, 2)), hash(2 ** 62), hash(-2 ** 62), hash(float("inf")), hash(0.1))
    c = {n for n in [20, 40, 60, 80, 100, 120, 140, 160, 180, 200, 220, 240, 260, 280, 300, 320, 340, 360, 380, 400]}
    print(c, {20, 40, 60, 80, 100, 120, 140, 160, 180, 200, 220, 240, 260, 280, 300, 320, 340, 360, 380, 400})
    print(isinstance(c, set), type(c).__name__, set() or "empty", {1} < {1, 2}, {1, 2} >= {2}, {1} == {1.0})
    try:
        {[1], 2}
    except TypeError as e:
        print("TE", e)
    try:
        set().pop()
    except KeyError as e:
        print("KE", e)
    x, y = {7, 8}
    print(x, y, sum({1, 2, 3}), max({4, 9, 2}), list({3, 1, 2}))
order()

def fuzz():
    s = set()
    t = {1, 2, 3}
    s.add(567)
    print(s, t)
    s.add(147)
    s.add(2144)
    s.add(2337)
    s.add(2028)
    s.add(302)
    s.add(236)
    s.add(2207)
    s.add(2266)
    s.add(864)
    if s:
        print(s.pop())
    s.discard(153)
    s.add(495)
    s.add(540)
    s.discard(8)
    s.discard(2743)
    s.add(2289)
    if s:
        print(s.pop())
    s.add(2866)
    s.add(194)
    if s:
        print(s.pop())
    t = t | {1701, 1702}
    s = s.copy()
    s.discard(6)
    s.add(686)
    t = t | {949, 950}
    s.add(1179)
    s.discard(36)
    s.add(249)
    s.add(1662)
    s.add(1351)
    s.add(1952)
    s.add(2687)
    s.add(2235)
    s.discard(35)
    t = t | {2384, 2385}
    s.discard(1818)
    s.intersection_update(range(0, 3000, 30))
    s.discard(2670)
    s.add(2823)
    print(s, t)
    s.add(2317)
    s.add(1530)
    s.add(1841)
    s.add(2452)
    s.add(191)
    s.add(1127)
    s.add(964)
    s.add(1983)
    s.add(1789)
    s.add(1088)
    s = s ^ t
    t = t | {1508, 1509}
    s.add(569)
    s.add(905)
    s.add(2363)
    s.add(1104)
    s.add(1666)
    s.discard(47)
    t = t | {2980, 2981}
    s.add(2737)
    s.add(1557.5)
    s.add(1564)
    s.add(2548)
    s.add(730)
    s.add(805)
    s.add(400)
    s.add(165)
    s.add(2271)
    s.add(365)
    s.add(801)
    if s:
        print(s.pop())
    if s:
        print(s.pop())
    print(s, t)
    if s:
        print(s.pop())
    s.add(1949)
    s.discard(1227)
    s.add(1353)
    s = s - {x for x in range(0, 3000, 60)}
    s.intersection_update(range(0, 3000, 30))
    s.discard(10)
    s.add(2174)
    s.add(2583)
    s = set(s) & t
    s.add(634)
    s.add(862)
    s.discard(29)
    if s:
        print(s.pop())
    s.add((749, 0))
    s.add((1591, 2))
    s = s - {x for x in range(0, 3000, 60)}
    s.add(1968)
    s.add(68)
    s.discard(23)
    s.add(2911)
    s.add(368)
    s.add(755)
    s.add(1926)
    if s:
        print(s.pop())
    s = set(s) & t
    s.add(297.5)
    s.intersection_update(range(0, 3000, 30))
    s = s - {x for x in range(0, 3000, 60)}
    s.add(1311.5)
    s.add(2906)
    s.add(1594)
    print(s, t)
    s = s - {x for x in range(0, 3000, 60)}
    s = s ^ t
    s.add(1856)
    s.add((548, 2))
    if s:
        print(s.pop())
    s.discard(486)
    s.add(2925)
    if s:
        print(s.pop())
    s = s - {x for x in range(0, 3000, 60)}
    s.add(747)
    s.intersection_update(range(0, 3000, 30))
    s.add(821)
    s.add(935)
    s = s.copy()
    s.add(1666)
    s.intersection_update(range(0, 3000, 30))
    s.discard(26)
    s.intersection_update(range(0, 3000, 30))
    s.add(571)
    s.discard(26)
    s = s.copy()
    s.add(563)
    s.add(1889)
    if s:
        print(s.pop())
    s.discard(25)
    s.add(384.5)
    s.add(1084)
    s.add(350)
    s.discard(2250)
    s = s - {x for x in range(0, 3000, 60)}
    s.add(2458)
    s.discard(27)
    s.discard(34)
    print(s, t)
    s.discard(4)
    s.intersection_update(range(0, 3000, 30))
    s.add(1557)
    s.add(247)
    t = t | {1704, 1705}
    s.add(2692)
    s.add(451)
    t = t | {535, 536}
    s.add(512)
    s = s - {x for x in range(0, 3000, 60)}
    s.add(1945)
    s.add(2685)
    s.intersection_update(range(0, 3000, 30))
    s = s ^ t
    s.add(1675)
    s.add(1254)
    s.add(1448)
    s.add(2219)
    s.discard(2830)
    s.add(2069)
    if s:
        print(s.pop())
    s.add(1063)
    s.add(693)
    s.add(480)
    s.add((2718, 2))
    s.add((1009, 1))
    s.add(2147)
    s.discard(1289)
    s.add(2768)
    s.add(246)
    s.add(18)
    if s:
        print(s.pop())
    print(s, t)
    s.add(860)
    s.add(448)
    s.discard(19)
    if s:
        print(s.pop())
    s.discard(926)
    s.add(776)
    s.add(793)
    s.add(1998)
    t = t | {1058, 1059}
    s.add(24)
    s.add(2952)
    s.discard(6)
    s.add(1781)
    s.add(2612)
    s.add(1977)
    s.discard(0)
    t = t | {890, 891}
    s.add(2844)
    s = s ^ t
    s.add(1373)
    s.add(2511)
    s = s - {x for x in range(0, 3000, 60)}
    s.add(176)
    s.add(1510)
    s.add(1150)
    s.add(709)
    s.add(1776)
    s.add(1441)
    s.add(91)
    s.add(699)
    s.add(1513)
    print(s, t)
    s.add(1092)
    s.discard(773)
    s.discard(-30)
    s.add(317)
    s.add(2353)
    s.add(42)
    s.add(2529)
    s.add(2348)
    t = t | {2882, 2883}
    s.add(2393.5)
    s.add(1285)
    s = s ^ t
    s.add(2916)
    if s:
        print(s.pop())
    s.add(2878)
    s.add(2821)
    s.add((520, 2))
    s.discard(15)
    s.add(121)
    s.add(1427)
    s.intersection_update(range(0, 3000, 30))
    s.add(27)
    if s:
        print(s.pop())
    s.add(1030)
    s.add(237)
    s = s - {x for x in range(0, 3000, 60)}
    t = t | {220, 221}
    s = s - {x for x in range(0, 3000, 60)}
    s.add(254)
    s = set(s) & t
    s = s ^ t
    s.add(2612)
    s = set(s) & t
    s.discard(50)
    print(s, t)
    s = s.copy()
    if s:
        print(s.pop())
    s.add(553)
    s.add(2618)
    s = s - {x for x in range(0, 3000, 60)}
    if s:
        print(s.pop())
    s.add(198)
    s.discard(2702)
    t = t | {2717, 2718}
    s.discard(33)
    s.discard(1860)
    s.add(301)
    s.add(263)
    s.add((1790, 5))
    s.add(813)
    s.add(319)
    s.add(2096)
    s.add(1422)
    s.add(2537)
    s.discard(51)
    s.add(1941)
    s.add(601)
    s.add(1963)
    t = t | {1610, 1611}
    s.add(526)
    s.add(1490)
    s.add(1307)
    s.add(1335)
    s.intersection_update(range(0, 3000, 30))
    s = s ^ t
    s.add(1474)
    s.add(1548)
    s.add(1703)
    s = s - {x for x in range(0, 3000, 60)}
    s.add(161)
    print(s, t)
    s.intersection_update(range(0, 3000, 30))
    if s:
        print(s.pop())
    s.add(1038)
    s.add(1242)
    s.add(1479)
    s.add(1702.5)
    s.add(2219)
    s.discard(2897)
    s.add(2949)
    s.add(2468)
    s = s - {x for x in range(0, 3000, 60)}
    s.add(2203)
    s.add(1884)
    s.add(1104)
    s.add(2977)
    s = s - {x for x in range(0, 3000, 60)}
    s.add(2636)
    s.add(1929)
    s.discard(1565)
    s.add(612)
    s.add(2000)
    s.discard(5)
    s.add(2193)
    s.add(321)
    s.add(2226)
    s.add(929)
    s.add(2283)
    s.add(32)
    s = s - {x for x in range(0, 3000, 60)}
    s.add(2096)
    s.add(1056)
    s.add(204)
    s.discard(22)
    s.add(2011)
    s.discard(834)
    s.add(967)
    print(s, t)
    s.add(2595)
    s.add(1228)
    s = set(s) & t
    s.add(1691)
    s = s ^ t
    s.add(1553)
    s.add(396)
    s.add(572)
    s.discard(2743)
    s = s ^ t
    s.add(111)
    s.add(464)
    s.add(103)
    if s:
        print(s.pop())
    s.add(2556)
    s.add(409)
    s.add(1180)
    s.discard(2337)
    s.add(865)
    s.add(-46.5)
    s.add(1185)
    s.intersection_update(range(0, 3000, 30))
    s.discard(911)
    s.add(1636)
    s = s ^ t
    s.add(745)
    s.discard(12)
    s.add(883)
    t = t | {1466, 1467}
    s.add(89)
    t = t | {2892, 2893}
    s.add(2745)
    print(s, t, len(s))
fuzz()
