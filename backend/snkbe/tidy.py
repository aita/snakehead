# SPDX-License-Identifier: MIT
"""Passes over a function held in numbers (`flat.py`) that change nothing it says: needless parameters, needless blocks, needless
instructions."""

from __future__ import annotations

from snkbe.flat import INT, Flat


def ways_in(f: Flat) -> list[list[int]]:
    """By block: the edges that go there from a block that is reached."""
    none: list[int] = []
    out = [none] * len(f.insts)
    for b in f.order:
        first = f.edges[f.insts[b][-1]]
        for e in range(first, first + f.ways_out(b)):
            to = f.to[e]
            if out[to]:
                out[to].append(e)
            else:
                out[to] = [e]
    return out


def reduce_params(f: Flat) -> None:
    """Takes out the parameters of blocks that are always the same value."""
    if not any([len(f.takes[b]) > 0 for b in f.order]):
        return
    ways = ways_in(f)
    same = f.same
    some = False
    changed = True
    while changed:
        changed = False
        for b in f.order:
            takes = f.takes[b]
            for k in range(len(takes)):
                p = takes[k]
                if same[p] != p:
                    continue
                one = -1
                for e in ways[b]:
                    v = f.find(f.given[e][k])
                    if v == p or v == one:
                        continue
                    if one >= 0:
                        one = -2
                        break
                    one = v
                if one >= 0:
                    same[p] = one
                    changed = some = True
    if some:
        settle(f, ways)


def settle(f: Flat, ways: list[list[int]]) -> None:
    """Drops the parameters that are known to be another value."""
    for b in f.order:
        takes = f.takes[b]
        if not takes:
            continue
        kept = [k for k in range(len(takes)) if f.same[takes[k]] == takes[k]]
        if len(kept) == len(takes):
            continue
        f.takes[b] = [takes[k] for k in kept]
        for e in ways[b]:
            given = f.given[e]
            f.given[e] = [given[k] for k in kept]


def skip_empty(f: Flat) -> None:
    """An edge to a block that only goes on goes there at once (one with parameters stays: something else may read them)."""
    changed = False
    for b in f.order:
        first = f.edges[f.insts[b][-1]]
        for e in range(first, first + f.ways_out(b)):
            to = f.to[e]
            left = len(f.order)  # (they may go round)
            while left and len(f.insts[to]) == 1 and not f.takes[to] and f.shape[f.insts[to][0]] == f.shapes.br:
                on = f.edges[f.insts[to][0]]
                left -= 1
                f.to[e] = f.to[on]
                f.given[e] = list(f.given[on])
                changed = True
                to = f.to[e]
    if changed:
        f.drop_unreached()


def join_blocks(f: Flat, exits: bool = True) -> None:
    """A block that one `br` alone goes to is the rest of the block with the `br`. Without `exits`: but for those that end in `unreachable`,
    which somebody will still fill."""
    ways = [0] * len(f.insts)
    for b in f.order:
        first = f.edges[f.insts[b][-1]]
        for e in range(first, first + f.ways_out(b)):
            ways[f.to[e]] += 1
    gone = [False] * len(f.insts)
    for b in f.order:
        if gone[b]:
            continue
        while f.shape[f.insts[b][-1]] == f.shapes.br:
            e = f.edges[f.insts[b][-1]]
            to = f.to[e]
            if ways[to] != 1 or to == b or not exits and f.shape[f.insts[to][-1]] == f.shapes.unreachable:
                break
            takes = f.takes[to]
            for k in range(len(takes)):
                f.same[takes[k]] = f.find(f.given[e][k])
            f.insts[b].pop()
            f.insts[b] += f.insts[to]
            first = f.edges[f.insts[b][-1]]
            for x in range(first, first + f.ways_out(b)):
                f.source[x] = b
            gone[to] = True
            if to in f.exits:  # (what leads there alone is seldom done either)
                f.exits[b] = True
    f.order = [b for b in f.order if not gone[b]]


def drop_unused(f: Flat) -> None:
    """A walk up, so that what only fed something unused goes with it (around a loop it stays)."""
    used = [False] * len(f.type)
    for b in f.order:
        first = f.edges[f.insts[b][-1]]
        for e in range(first, first + f.ways_out(b)):
            given = f.given[e]
            for k in range(len(given)):
                v = f.find(given[k])
                given[k] = v
                used[v] = True
    all_shapes = f.shapes.all
    for b in reversed(f.order):
        kept: list[int] = []
        for n in reversed(f.insts[b]):
            sh = all_shapes[f.shape[n]]
            if not sh.keep:
                r = f.first[n]
                wanted = used[r]
                if not wanted and len(sh.results) > 1:
                    wanted = used[r + 1]
                if not wanted:
                    continue
            args = f.args[n]
            for k in range(len(args)):
                v = f.find(args[k])
                args[k] = v
                used[v] = True
            kept.append(n)
        kept.reverse()
        f.insts[b] = kept


def go_past(f: Flat) -> bool:
    """A block that only asks which way to go, of a value that each way in brings: who brings a number goes where that leads, and who has
    nothing else to go to asks itself. Only where nothing else reads what the block was given. Not at a loop's head."""
    g = f.graph()
    brif = f.shapes.brif
    asks: list[int] = []
    for b in f.order:
        last = f.insts[b][-1]
        if len(f.insts[b]) == 1 and f.shape[last] == brif and f.args[last][0] in f.takes[b] and not any([g.back_edge(p, b) for p in g.preds[b]]):
            asks.append(b)
    if not asks:
        return False
    # (by parameter of these: the block where it may be read)
    home = {p: b for b in asks for p in f.takes[b]}
    good = {b: True for b in asks}
    for b in f.order:
        for n in f.insts[b]:
            for v in f.args[n]:
                if v in home and home[v] != b:
                    good[home[v]] = False
        for e in f.out(b):
            for v in f.given[e]:
                if v in home and home[v] != b:
                    good[home[v]] = False
    ways = ways_in(f)
    changed = False
    for b in asks:
        last = f.insts[b][-1]
        if not good[b]:
            continue
        k = f.takes[b].index(f.args[last][0])
        first = f.edges[last]
        for e in ways[b]:
            if f.to[e] != b:
                continue
            given = f.given[e]
            v = given[k]
            brought = {f.takes[b][i]: given[i] for i in range(len(given))}
            if f.what[v] == INT:
                x = first if f.num[v] else first + 1
                f.to[e] = f.to[x]
                f.given[e] = [brought.get(w, w) for w in f.given[x]]
                changed = True
                continue
            p = f.source[e]
            end = f.insts[p][-1]
            if f.shape[end] != f.shapes.br or p == b:
                continue
            f.here = p
            f.shape[end] = brif
            f.args[end] = [v]
            f.edges[end] = f.edge(f.to[first], [brought.get(w, w) for w in f.given[first]])
            f.edge(f.to[first + 1], [brought.get(w, w) for w in f.given[first + 1]])
            changed = True
    if changed:
        f.drop_unreached()
    return changed


def tidy(f: Flat) -> None:
    """What is left to do when the ranges are known."""
    skip_empty(f)
    join_blocks(f)
    drop_unused(f)
