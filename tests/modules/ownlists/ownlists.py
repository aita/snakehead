# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A change of a list that a typed object holds, however dynamic code came to it, is one of the object's."""

import copy

import holder


def own_0(h):
    try:
        h.xs().append(5)
    except TypeError:
        print("TypeError")


def own_1(h):
    try:
        h.pxs.append(5)
    except TypeError:
        print("TypeError")


def own_2(h):
    try:
        h._xs.append(5)
    except TypeError:
        print("TypeError")


def own_3(h):
    try:
        h.rows()[0].append(9)
    except TypeError:
        print("TypeError")


def own_4(h):
    try:
        h.rows().append([3])
    except TypeError:
        print("TypeError")


def own_5(h):
    try:
        h._rows[0].append(9)
    except TypeError:
        print("TypeError")


def own_6(h):
    try:
        h.t()[0].append(4)
    except TypeError:
        print("TypeError")


def own_7(h):
    try:
        h._t[0].append(4)
    except TypeError:
        print("TypeError")


def own_8(h):
    try:
        h.o().append(4)
    except TypeError:
        print("TypeError")


def own_9(h):
    try:
        h.ts()[0][0].append(4)
    except TypeError:
        print("TypeError")


def own_10(h):
    try:
        holder.gxs().append(4)
    except TypeError:
        print("TypeError")


def own_11(h):
    try:
        holder.glob.append(4)
    except TypeError:
        print("TypeError")


def own_12(h):
    try:
        next(iter(h.rows())).append(4)
    except TypeError:
        print("TypeError")


def own_13(h):
    try:
        [r.append(7) for r in h.rows()]
    except TypeError:
        print("TypeError")


def own_14(h):
    try:
        list(h.rows())[0].append(4)
    except TypeError:
        print("TypeError")


def own_15(h):
    try:
        (h.rows() + [])[1].append(4)
    except TypeError:
        print("TypeError")


def own_16(h):
    try:
        h.rows()[0:1][0].append(4)
    except TypeError:
        print("TypeError")


def own_17(h):
    try:
        getattr(h, "xs")().append(4)
    except TypeError:
        print("TypeError")


def held_0(h):
    try:
        for r in h.each():
            r.append(4)
    except TypeError:
        print("TypeError")


def held_1(h):
    try:
        for i, r in h.pairs():
            r.append(i)
    except TypeError:
        print("TypeError")


def held_2(h):
    try:
        h.give()
    except TypeError:
        print("TypeError")


def held_3(h):
    try:
        holder.grid[1].append(5)
        holder.grid[0][0] = 9
    except TypeError:
        print("TypeError")


def held_4(h):
    try:
        h.deep[0][0].append(5)
        h.deep[0].append([6])
        print(h.deep)
    except TypeError:
        print("TypeError")


def held_5(h):
    try:
        h.d.rows[0].append(2)
        h.d.pair[0].append("b")
        h.d.pair[1].append(2.5)
    except TypeError:
        print("TypeError")


def held_9(h):
    try:
        h.rows.append(h.rows[0])
        h.rows[2].append(8)
    except TypeError:
        print("TypeError")


def held_10(h):
    try:
        h.rows[0] = h.xs
        h.xs.append(3)
    except TypeError:
        print("TypeError")


def held_11(h):
    try:
        a, b = h.rows
        a.append(5)
        b += [6]
    except TypeError:
        print("TypeError")


def held_12(h):
    try:
        print(
            h.rows[0] is h.rows[0],
            h.rows[0] is h.rows[1],
            h.rows == [[1], [2]],
            [1] in h.rows,
            h.rows.index([2]),
        )
    except TypeError:
        print("TypeError")


def held_13(h):
    try:
        c = copy.copy(h.rows)
        c.append([5])
        c[0].append(6)
        print(c)
    except TypeError:
        print("TypeError")


def held_14(h):
    try:
        c = copy.deepcopy(h.rows)
        c[0].append(6)
        print(c)
    except TypeError:
        print("TypeError")


def held_15(h):
    try:
        h.rows.sort(key=lambda r: -r[0])
        h.rows[0].append(4)
    except TypeError:
        print("TypeError")


def held_16(h):
    try:
        h.rows.reverse()
        h.rows.pop()
        h.rows.insert(0, [4])
        h.rows[0].append(1)
    except TypeError:
        print("TypeError")


def held_17(h):
    try:
        print(
            sorted(h.rows),
            len(h.rows),
            str(h.rows),
            sum(h.rows[0]),
            h.rows + [[3]],
            h.rows * 2,
        )
    except TypeError:
        print("TypeError")


def held_18(h):
    try:
        x = h.rows[1:]
        x[0].append(5)
        x.append("any")
        print(x)
    except TypeError:
        print("TypeError")


def held_19(h):
    try:
        del h.rows[0]
        h.rows.extend([[7], [8]])
        h.rows[-1][0] = 6
    except TypeError:
        print("TypeError")


for h in [holder.Own(), "s", 1]:
    if not isinstance(h, (str, int)):
        for f in (
            own_0,
            own_1,
            own_2,
            own_3,
            own_4,
            own_5,
            own_6,
            own_7,
            own_8,
            own_9,
            own_10,
            own_11,
            own_12,
            own_13,
            own_14,
            own_15,
            own_16,
            own_17,
        ):
            f(h)
            print(h.show(), holder.glob)
for f in (
    held_0,
    held_1,
    held_2,
    held_3,
    held_4,
    held_5,
    held_9,
    held_10,
    held_11,
    held_12,
    held_13,
    held_14,
    held_15,
    held_16,
    held_17,
    held_18,
    held_19,
):
    for h in [holder.C(), "s", 1]:
        if not isinstance(h, (str, int)):
            f(h)
            print(h.show(), holder.grid, holder.total())
