# SPDX-License-Identifier: MIT
"""A checker of the proofs `snakehead check --certificates FILE` writes (docs/design/relations.md, section 8).

    python tests/certificates.py FILE

It shares nothing with the compiler: it computes each certificate again over Python's integers and looks at
what the certificate starts from, which is a fact of the function, an atom's bound or definition, or the
negated goal; and it derives what a join or a loop had to prove on each edge from the fact it keeps.
tests/relations_test.py runs it on the tests' programs and on random ones. What it cannot see is whether a
fact holds at the place that uses it: the document says where it was found, not for how long it holds.
"""
from __future__ import annotations

import json
import sys
from pathlib import Path
from typing import Any

Term = tuple[int, dict[int, int]]


class Refused(Exception):
    pass


def need(ok: bool, what: str) -> None:
    if not ok:
        raise Refused(what)


def term(j: Any, atoms: int) -> Term:
    need(set(j) == {"k", "cs"}, "a term's keys")
    cs = [(a, int(c)) for a, c in j["cs"]]
    need(all(0 <= a < atoms and c != 0 for a, c in cs), "a term's atoms")
    need(all(x < y for (x, _), (y, _) in zip(cs, cs[1:])), "the order of a term's atoms")
    return int(j["k"]), dict(cs)


def plus(x: Term, y: Term, times: int = 1) -> Term:
    cs = dict(x[1])
    for a, c in y[1].items():
        cs[a] = cs.get(a, 0) + times * c
    return x[0] + times * y[0], {a: c for a, c in cs.items() if c != 0}


def derive(hyps: list[Term], steps: Any) -> Term:
    """The last line: true of any integers the hypotheses are true of."""
    need(len(steps) > 0, "a certificate without a step")
    lines = list(hyps)
    for s in steps:
        need(set(s) == {"parts", "div"}, "a step's keys")
        total: Term = (0, {})
        for line, factor in s["parts"]:
            need(0 <= line < len(lines) and int(factor) > 0, "a step's part")
            total = plus(total, lines[line], int(factor))
        div = int(s["div"])
        need(div > 0 and all(c % div == 0 for c in total[1].values()), "a step's divisor")
        lines.append((total[0] // div, {a: c // div for a, c in total[1].items()}))
    return lines[-1]


class Function:
    def __init__(self, j: Any) -> None:
        self.name = j["name"]
        n = len(j["atoms"])
        self.n = n
        self.low = [None if a["lo"] is None else int(a["lo"]) for a in j["atoms"]]
        self.high = [None if a["hi"] is None else int(a["hi"]) for a in j["atoms"]]
        self.defs = [[term(d, n) for d in a["defs"]] for a in j["atoms"]]
        self.facts = [term(f["t"], n) for f in j["facts"]]
        self.count = 0
        for f in j["facts"]:
            need(f["meet"] is None or 0 <= f["meet"] < len(j["meets"]), "a fact's meet")
        for i, (f, t) in enumerate(zip(j["facts"], self.facts)):
            if f["rule"] is not None:
                need(f["meet"] is None, "a rule's fact is no meet's")
                self.rule(f["rule"], t)
                need(all(at[0] < i for p in f["rule"]["proofs"] for kind, *at in p["why"] if kind == "fact"), "a rule's proofs use older facts")
        for m in j["meets"]:
            self.meet(m)
        # a fact a meet kept is one that meet proves
        proven = {(i, k["fact"]) for i, m in enumerate(j["meets"]) for k in m["facts"]}
        for i, f in enumerate(j["facts"]):
            need(f["meet"] is None or (f["meet"], i) in proven, "a fact its meet does not prove")
        for g in j["goals"]:
            need(g["proof"]["goal"] is not None, "a goal without its term")
            self.proof(g["proof"])

    def proof(self, p: Any) -> Term | None:
        """The goal of a proof that holds; None: of one that its place is not reached."""
        self.count += 1
        goal = None if p["goal"] is None else term(p["goal"], self.n)
        hyps = [term(h, self.n) for h in p["hyps"]]
        need(len(hyps) == len(p["why"]), "a reason for each hypothesis")
        for h, (kind, *at) in zip(hyps, p["why"]):
            if kind == "goal":
                need(goal is not None and h == plus((-1, {}), goal, -1), "the negated goal")
            elif kind == "fact":
                need(h == self.facts[at[0]], "a fact")
            elif kind == "lo":
                low = self.low[at[0]]
                need(low is not None and h == (-low, {at[0]: 1}), "an atom's lower bound")
            elif kind == "hi":
                high = self.high[at[0]]
                need(high is not None and h == (high, {at[0]: -1}), "an atom's upper bound")
            elif kind == "def":
                need(h == self.defs[at[0]][at[1]], "an atom's definition")
            else:
                raise Refused(f"an unknown reason {kind!r}")
        last = derive(hyps, p["steps"])
        need(not last[1] and last[0] < 0, "the last line is no contradiction")
        return goal

    def rule(self, r: Any, fact: Term) -> None:
        """a | b and a ^ b of 0 <= a, b < 2**k are below 2**k."""
        need(r["k"] in ("or", "xor") and r["bits"] >= 0, "a rule's kind")
        value = term(r["value"], self.n)
        top: Term = (2 ** r["bits"] - 1, {})
        need(fact == plus(top, value, -1), "the fact a rule gives")
        need(len(r["of"]) == 2, "a rule's operands")
        want = [g for t in (term(o, self.n) for o in r["of"]) for g in (t, plus(top, t, -1))]
        need([self.proof(p) for p in r["proofs"]] == want, "a rule's proofs")

    def meet(self, m: Any) -> None:
        need(m["k"] in ("join", "loop"), "a meet's kind")
        edges = len(m["unreached"])
        need(edges == 2 if m["k"] == "join" else edges >= 1, "a meet's edges")
        for u in m["unreached"]:
            if u is not None:
                need(self.proof(u) is None, "an edge that is not reached has no goal")
        values = [(a["atom"], [term(v, self.n) for v in a["values"]]) for a in m["atoms"]]
        need(all(len(vs) == edges for _, vs in values), "a value for each edge")
        # What holds before the meet cannot rest on what it keeps: the proofs of a join's edges and of a loop's entry are
        # from facts older than its own (the numbers are by age). A loop's ends may use them: the induction.
        own = [k["fact"] for k in m["facts"] if k["fact"] is not None]
        before = range(edges) if m["k"] == "join" else range(1)
        for p in [m["unreached"][e] for e in before] + [k["edges"][e] for k in m["facts"] if len(k["edges"]) == edges for e in before]:
            need(p is None or all(at[0] < min(own, default=len(self.facts)) for kind, *at in p["why"] if kind == "fact"), "an edge's proof uses older facts")
        # the bounds of a join's new atoms are proven here, nowhere else
        if m["k"] == "join":
            kept = [term(k["t"], self.n) for k in m["facts"] if k["fact"] is None]
            for a, _ in values:
                low, high = self.low[a], self.high[a]
                need(low is None or (-low, {a: 1}) in kept, "a lower bound of a join's atom without a proof")
                need(high is None or (high, {a: -1}) in kept, "an upper bound of a join's atom without a proof")
        for kept in m["facts"]:
            t = term(kept["t"], self.n)
            if kept["fact"] is not None:
                need(self.facts[kept["fact"]] == t, "a kept fact")
            need(len(kept["edges"]) == edges, "a proof for each edge")
            for e, p in enumerate(kept["edges"]):
                if p is None:
                    need(m["unreached"][e] is not None, "an edge without a proof")
                    continue
                there: Term = (t[0], {a: c for a, c in t[1].items() if a not in dict(values)})
                for a, vs in values:
                    if a in t[1]:
                        there = plus(there, vs[e], t[1][a])
                need(self.proof(p) == there, "the kept fact with the edge's values")


def check(path: Path) -> tuple[int, list[str], list[str]]:
    """How many proofs hold, what is refused, and the functions whose document says it is not complete."""
    j = json.loads(path.read_text(encoding="utf-8"))
    if j.get("format") != "snakehead-relations" or j.get("version") != 2:
        return 0, ["not the relations' format, version 2"], []
    held, refused, partial = 0, list[str](), list[str]()
    for m in j["modules"]:
        for f in m["functions"]:
            if f["complete"] is not True:
                partial.append(f"{m['module']}.{f['name']}")
                continue
            try:
                held += Function(f).count
            except (Refused, KeyError, IndexError, TypeError, ValueError) as e:
                refused.append(f"{m['module']}.{f['name']}: {type(e).__name__}: {e}")
    return held, refused, partial


def main() -> int:
    if len(sys.argv) != 2:
        print(__doc__)
        return 2
    held, refused, partial = check(Path(sys.argv[1]))
    for p in partial:
        print("NOT COMPLETE " + p)
    for r in refused:
        print("REFUSED " + r)
    print(f"{held} proofs hold, {len(refused)} functions refused, {len(partial)} not complete")
    return 1 if refused or partial else 0


if __name__ == "__main__":
    sys.exit(main())
