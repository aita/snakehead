# SPDX-License-Identifier: MIT
"""A checker of the proofs `snakehead check -X certificates=FILE` writes (docs/design/relations.md, section 8).

    python tests/certificates.py FILE
    python tests/certificates.py --programs [FILE ...] [--snakehead PATH] [--shard K/N] [-j N]

It shares nothing with the compiler: it computes each certificate again over Python's integers and looks at
what the certificate starts from, which is a fact of the function, an atom's bound or definition, or the
negated goal; and it derives what a join or a loop had to prove on each edge from the fact it keeps.
tests/relations_test.py runs it on the tests' programs and on random ones. What it cannot see is whether a
fact holds at the place that uses it: the document says where it was found, not for how long it holds.

The document lists besides what the compiled code goes by: each check that is gone and each range that relations
cut, read from the compiler's answers and not from its proofs. One without a proof that holds is refused (UNPROVEN).
--programs does this for every program of the corpus test and prints how many there are; it is what CI runs.
"""
from __future__ import annotations

import argparse
import concurrent.futures
import json
import os
import re
import subprocess
import sys
import tempfile
from collections import Counter
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parent.parent
Term = tuple[int, dict[int, int]]


class Refused(Exception):
    pass


def need(ok: bool, what: str) -> None:
    if not ok:
        raise Refused(what)


def keys(j: Any, *names: str) -> None:
    need(type(j) is dict and set(j) == set(names), "the keys " + ", ".join(names))


def items(j: Any) -> list[Any]:
    need(type(j) is list, "a list")
    out: list[Any] = j
    return out


def number(j: Any) -> int:
    """An integer the proofs compute with: a decimal string."""
    need(type(j) is str and re.fullmatch(r"-?[0-9]+", j, re.ASCII) is not None, "a number")
    return int(j)


def place(j: Any, end: int) -> int:
    """A place in a list of [end]. (Python would take -1 for the last one, and True for 1.)"""
    need(type(j) is int and 0 <= j < end, "a place in a list")
    out: int = j
    return out


def term(j: Any, atoms: int) -> Term:
    keys(j, "k", "cs")
    cs = [(place(a, atoms), number(c)) for a, c in items(j["cs"])]
    need(all(c != 0 for _, c in cs), "a term's factor")
    need(all(x < y for (x, _), (y, _) in zip(cs, cs[1:])), "the order of a term's atoms")
    return number(j["k"]), dict(cs)


def plus(x: Term, y: Term, times: int = 1) -> Term:
    cs = dict(x[1])
    for a, c in y[1].items():
        cs[a] = cs.get(a, 0) + times * c
    return x[0] + times * y[0], {a: c for a, c in cs.items() if c != 0}


def derive(hyps: list[Term], steps: Any) -> Term:
    """The last line: true of any integers the hypotheses are true of."""
    need(len(items(steps)) > 0, "a certificate without a step")
    lines = list(hyps)
    for s in steps:
        keys(s, "parts", "div")
        total: Term = (0, {})
        for line, factor in items(s["parts"]):
            need(number(factor) > 0, "a step's factor")
            total = plus(total, lines[place(line, len(lines))], number(factor))
        div = number(s["div"])
        need(div > 0 and all(c % div == 0 for c in total[1].values()), "a step's divisor")
        lines.append((total[0] // div, {a: c // div for a, c in total[1].items()}))
    return lines[-1]


def bound(j: Any) -> int | None:
    return None if j is None else number(j)


def increasing(j: Any) -> list[int]:
    ns = [x["n"] for x in j]
    need(all(type(n) is int for n in ns) and all(x < y for x, y in zip(ns, ns[1:])), "the numbers by age")
    return ns


class Function:
    """What rests on what is well-founded by age: every atom and fact has a number `n`, one counter for both. What
    a join proves on its edges, a loop at its entry and a rule of its operands uses atoms and facts older than the
    join, the loop or the rule's fact; what they give is newer. The ends of a loop's passes may use what the loop keeps:
    that is the induction."""

    def __init__(self, j: Any) -> None:
        keys(j, "name", "complete", "atoms", "facts", "meets", "goals")
        for a in items(j["atoms"]):
            keys(a, "n", "name", "lo", "hi", "defs")
        for f in items(j["facts"]):
            keys(f, "n", "t", "at", "meet", "rule")
        self.name = j["name"]
        n = len(j["atoms"])
        self.n = n
        self.atom_age, self.fact_age = increasing(j["atoms"]), increasing(j["facts"])
        self.low = [bound(a["lo"]) for a in j["atoms"]]
        self.high = [bound(a["hi"]) for a in j["atoms"]]
        self.defs = [[term(d, n) for d in items(a["defs"])] for a in j["atoms"]]
        self.facts = [term(f["t"], n) for f in j["facts"]]
        self.count = 0
        for i, (f, t) in enumerate(zip(j["facts"], self.facts)):
            if f["rule"] is not None:
                need(f["meet"] is None, "a rule's fact is no meet's")
                self.rule(f["rule"], t, self.fact_age[i])
        made = [place(a["atom"], n) for m in items(j["meets"]) for a in items(m["atoms"])]
        need(len(set(made)) == len(made), "an atom is new once")
        for m in j["meets"]:
            self.meet(m)
        # a fact a meet kept is one that meet proves
        proven = {(i, k["fact"]) for i, m in enumerate(j["meets"]) for k in m["facts"] if k["fact"] is not None}
        for i, f in enumerate(j["facts"]):
            need(f["meet"] is None or (place(f["meet"], len(j["meets"])), i) in proven, "a fact its meet does not prove")
        # what is proven of each operation: (its number, what) and the constant bounds
        self.proven: dict[tuple[int, str], list[int]] = {}
        for g in items(j["goals"]):
            keys(g, "k", "at", "text", "used", "node", "of", "value", "proof")
            goal = self.proof(g["proof"])
            need(goal is not None, "a goal without its term")
            if g["node"] is None:
                continue
            value = 0
            if g["k"] in ("low", "high"):
                value, of = number(g["value"]), term(g["of"], n)
                need(goal == (plus(of, (value, {}), -1) if g["k"] == "low" else plus((value, {}), of, -1)), "a bound's goal")
            self.proven.setdefault((place(g["node"], sys.maxsize), g["k"]), []).append(value)

    def proof(self, p: Any, age: int | None = None) -> Term | None:
        """The goal of a proof that holds; None: of one that its place is not reached. [age]: it rests on what
        is no newer."""
        self.count += 1
        keys(p, "goal", "hyps", "why", "steps")
        goal = None if p["goal"] is None else term(p["goal"], self.n)
        hyps = [term(h, self.n) for h in items(p["hyps"])]
        need(len(hyps) == len(items(p["why"])), "a reason for each hypothesis")

        def old(ages: list[int], i: int) -> None:
            need(age is None or ages[i] <= age, "a proof that uses only what is older")

        for t in hyps + ([] if goal is None else [goal]):
            for a in t[1]:
                old(self.atom_age, a)
        for h, (kind, *at) in zip(hyps, p["why"]):
            need(len(at) == {"goal": 0, "fact": 1, "lo": 1, "hi": 1, "def": 2}.get(kind, -1), "a reason's kind")
            if kind == "goal":
                need(goal is not None and h == plus((-1, {}), goal, -1), "the negated goal")
            elif kind == "fact":
                i = place(at[0], len(self.facts))
                old(self.fact_age, i)
                need(h == self.facts[i], "a fact")
            else:
                a = place(at[0], self.n)
                old(self.atom_age, a)
                if kind == "lo":
                    low = self.low[a]
                    need(low is not None and h == (-low, {a: 1}), "an atom's lower bound")
                elif kind == "hi":
                    high = self.high[a]
                    need(high is not None and h == (high, {a: -1}), "an atom's upper bound")
                else:
                    need(h == self.defs[a][place(at[1], len(self.defs[a]))], "an atom's definition")
        last = derive(hyps, p["steps"])
        need(not last[1] and last[0] < 0, "the last line is no contradiction")
        return goal

    def rule(self, r: Any, fact: Term, age: int) -> None:
        """a | b and a ^ b of 0 <= a, b < 2**k are below 2**k."""
        keys(r, "k", "bits", "value", "of", "proofs")
        need(r["k"] in ("or", "xor"), "a rule's kind")
        value = term(r["value"], self.n)
        top: Term = (2 ** place(r["bits"], 64) - 1, {})
        need(fact == plus(top, value, -1), "the fact a rule gives")
        need(len(items(r["of"])) == 2, "a rule's operands")
        want = [g for t in (term(o, self.n) for o in r["of"]) for g in (t, plus(top, t, -1))]
        need([self.proof(p, age - 1) for p in items(r["proofs"])] == want, "a rule's proofs")

    def meet(self, m: Any) -> None:
        keys(m, "k", "age", "at", "atoms", "unreached", "facts")
        need(m["k"] in ("join", "loop"), "a meet's kind")
        age: int = m["age"]
        need(type(age) is int, "a meet's age")
        edges = len(items(m["unreached"]))
        need(edges == 2 if m["k"] == "join" else edges >= 1, "a meet's edges")
        # what the proofs of an edge may rest on: what was there before the meet, but for the ends of a loop's passes
        rests = [age if m["k"] == "join" or e == 0 else None for e in range(edges)]
        made = {place(new["atom"], self.n) for new in items(m["atoms"])}

        def edge(p: Any, e: int) -> Term | None:
            """A proof of the edge [e]. A loop's counter may be older than the loop; nothing at the entry may speak of it."""
            need(rests[e] is None or not any(a in made for t in [p["goal"] or {"cs": []}, *p["hyps"]] for a, _ in t["cs"]), "a new atom before the meet")
            return self.proof(p, rests[e])

        refuted = [False] * edges
        for e, u in enumerate(m["unreached"]):
            if u is not None:
                need(edge(u, e) is None, "an edge that is not reached has no goal")
                refuted[e] = True
        values: dict[int, list[Term]] = {}
        for new in m["atoms"]:
            keys(new, "atom", "values")
            a = place(new["atom"], self.n)
            need(a not in values and (m["k"] == "loop" or self.atom_age[a] > age), "a new atom, once")
            values[a] = [term(v, self.n) for v in items(new["values"])]
            need(len(values[a]) == edges, "a value for each edge")
            for v, rest in zip(values[a], rests):
                need(rest is None or all(self.atom_age[b] <= rest and b not in made for b in v[1]), "a value of what was there before")
        bounds = list[Term]()
        for kept in items(m["facts"]):
            keys(kept, "t", "fact", "edges")
            t = term(kept["t"], self.n)
            if kept["fact"] is None:
                bounds.append(t)
            else:
                i = place(kept["fact"], len(self.facts))
                need(self.facts[i] == t and self.fact_age[i] > age, "a kept fact")
            need(len(items(kept["edges"])) == edges, "a proof for each edge")
            for e, p in enumerate(kept["edges"]):
                if p is None:
                    need(refuted[e], "an edge without a proof")
                    continue
                there: Term = (t[0], {a: c for a, c in t[1].items() if a not in values})
                for a, vs in values.items():
                    if a in t[1]:
                        there = plus(there, vs[e], t[1][a])
                need(edge(p, e) == there, "the kept fact with the edge's values")
        # the bounds of a join's new atoms are proven here, nowhere else
        if m["k"] == "join":
            for a in values:
                low, high = self.low[a], self.high[a]
                need(low is None or (-low, {a: 1}) in bounds, "a lower bound of a join's atom without a proof")
                need(high is None or (high, {a: -1}) in bounds, "an upper bound of a join's atom without a proof")


KINDS = {"nonzero": ("nonzero",), "count": ("count",), "nonempty": ("nonempty",)}


def unproven(answer: Any, proven: dict[tuple[int, str], list[int]]) -> str | None:
    """What of an answer has no proof that holds."""
    keys(answer, "k", "node", "at", "lo", "hi")
    node, kind = answer["node"], answer["k"]
    if node is None:
        return "no proof names it"
    place(node, sys.maxsize)
    if kind == "range":
        lo, hi = bound(answer["lo"]), bound(answer["hi"])
        if lo is None and hi is None:
            return "a range cut by no bound"
        low, high = proven.get((node, "low"), []), proven.get((node, "high"), [])
        if lo is not None and (not low or min(low) != lo):
            return "its lower bound"
        if hi is not None and (not high or max(high) != hi):
            return "its upper bound"
        return None
    if kind in ("inside", "wraps"):
        if (node, "index_high") not in proven:
            return "index_high"
        if kind == "inside" and (node, "index_wrap") in proven:
            return "an index that may be negative"
        return None if (node, "index_low") in proven or kind == "wraps" and (node, "index_wrap") in proven else "index_low"
    need(kind in KINDS, "an answer's kind")
    return next((k for k in KINDS[kind] if (node, k) not in proven), None)


def once(pairs: list[tuple[str, Any]]) -> dict[str, Any]:
    need(len({k for k, _ in pairs}) == len(pairs), "a key once")
    return dict(pairs)


def check(path: Path, count: Counter[str] | None = None) -> tuple[int, list[str], list[str]]:
    """How many proofs hold, what is refused, and the functions whose document says it is not complete. [count]: gets
    how many answers there are of each kind."""
    try:
        j = json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=once)
        keys(j, "format", "version", "modules", "answers")
        for m in items(j["modules"]):
            keys(m, "module", "file", "functions")
    except (Refused, ValueError) as e:
        return 0, [f"no document: {type(e).__name__}: {e}"], []
    if j["format"] != "snakehead-relations" or j["version"] != 3:
        return 0, ["not the relations' format, version 3"], []
    held, refused, partial = 0, list[str](), list[str]()
    proven: dict[tuple[int, str], list[int]] = {}
    for m in j["modules"]:
        for f in m["functions"]:
            if f["complete"] is not True:
                partial.append(f"{m['module']}.{f['name']}")
                continue
            try:
                function = Function(f)
                held += function.count
                for k, values in function.proven.items():
                    proven.setdefault(k, []).extend(values)
            except (Refused, KeyError, IndexError, TypeError, ValueError, AttributeError) as e:
                refused.append(f"{m['module']}.{f['name']}: {type(e).__name__}: {e}")
    for a in j["answers"]:
        if count is not None:
            count[a["k"]] += 1
        try:
            why = unproven(a, proven)
        except (Refused, KeyError, TypeError) as e:
            why = f"{type(e).__name__}: {e}"
        if why is not None:
            refused.append(f"UNPROVEN {a}: {why}")
    return held, refused, partial


def programs(argv: list[str]) -> int:
    """Every program of the corpus test: its proofs hold, and every answer has one."""
    import corpus_test
    import shard

    ap = argparse.ArgumentParser()
    ap.add_argument("--programs", action="store_true")
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("-j", type=int, default=os.cpu_count() or 1)
    ap.add_argument("files", nargs="*", help="only these programs, by their paths from the repository's root")
    shard.add_option(ap)
    args = ap.parse_args(argv)

    def one(source: str) -> tuple[int, list[str], Counter[str]]:
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp, "p.json")
            r = subprocess.run([str(args.snakehead), "check", "-X", "no-ast-compare", "-X", f"certificates={path}", str(ROOT / source)],
                               capture_output=True, text=True, encoding="utf-8", stdin=subprocess.DEVNULL)
            if r.returncode != 0:
                return 0, [f"snakehead check: exit {r.returncode}: {r.stderr[-500:]}"], Counter()
            count = Counter[str]()
            held, refused, partial = check(path, count)
            return held, refused + ["NOT COMPLETE " + p for p in partial], count

    sources = args.shard.of(sorted({source for _, _, source, _ in corpus_test.PROGRAMS if not args.files or source in args.files}))
    total, held, failed = Counter[str](), 0, 0
    with concurrent.futures.ThreadPoolExecutor(args.j) as pool:
        for source, (n, wrong, count) in zip(sources, pool.map(one, sources)):
            held += n
            total += count
            if wrong:
                failed += 1
                print(f"FAIL {source}\n    " + "\n    ".join(wrong[:10]))
    checks = total["inside"] + total["wraps"] + total["nonzero"] + total["count"] + total["nonempty"]
    print(f"{len(sources)} programs, {failed} failed: {held} proofs hold")
    print(f"by relations: {checks} checks removed ({total['inside'] + total['wraps']} of an index, {total['nonzero']} of a divisor, "
          f"{total['count']} of a shift's count, {total['nonempty']} of a pop()), {total['range']} ranges narrowed; {'each' if not failed else 'NOT each'} with its certificate")
    return 1 if failed else 0


def main() -> int:
    if "--programs" in sys.argv:
        return programs(sys.argv[1:])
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
