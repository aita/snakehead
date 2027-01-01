# SPDX-License-Identifier: MIT
"""Random programs of dynamic code that give parse_args() an object of their own to fill, or have actions of their own, against CPython.

    python tests/argparse_fills_random_test.py [--seeds A:B] [--cpp] [--keep DIR]

Classes with fields of one type each, class attributes of the same names, setters and bases; an object of one is filled by `namespace=`, by the
second argument, by getattr(p, "parse_args"), by the method as a value, through a list or a call that is not followed, twice, and by a command
line that is wrong, which leaves the defaults. Actions that store by `self.dest`, by a name that is written there, or keep what they are given. Which attributes that stores into, and of
which classes, the flow of types says (docs/design/flow-types.md, 22): one that it misses is a type too narrow, a TypeError or another value
here. The register VM runs each; with --cpp the C++ path too.
"""

from __future__ import annotations

import random
import sys

from argparse_types_random_test import HEAD, argument
from stored_methods_random_test import main

KINDS = ["1", "2.5", "'s'", "None", "True", "[1]", "0", "'7'"]

ACTIONS = '''class Put(argparse.Action):
    def __call__(self, parser, namespace, values, option_string=None):
        setattr(namespace, self.dest, values)


class Twice(argparse.Action):
    def __init__(self, option_strings, dest, times=2, **kwargs):
        super().__init__(option_strings, dest, **kwargs)
        self.times = times
        self.seen = 0

    def __call__(self, parser, namespace, values, option_string=None):
        self.seen += 1
        setattr(namespace, self.dest, [values] * self.times)
        namespace.seen = self.seen


class Flag(argparse.Action):
    def __init__(self, option_strings, dest, **kwargs):
        super().__init__(option_strings, dest, nargs=0, **kwargs)

    def __call__(self, parser, namespace, values, option_string=None):
        namespace.flagged = option_string
        setattr(namespace, self.dest, len(values))


class More(argparse.Action):
    log = []

    def __call__(self, parser, namespace, values, option_string=None):
        old = getattr(namespace, self.dest, None)
        More.log.append(type(old).__name__)
        setattr(namespace, self.dest, (old, values))


class Keeps(Put):
    kept = None

    def __call__(self, parser, namespace, values, option_string=None):
        super().__call__(parser, namespace, values, option_string)
        Keeps.kept = namespace


'''


def quiet(seed: int) -> str:
    """One whose objects stay where the compiler follows them, so that most names keep a type: what is missed shows."""
    r = random.Random(seed)
    typed = {"int": ["3", "12"], "float": ["2.5", "7"], "str": ["ab", "9"], "str.upper": ["ab"], "half": ["5"], "bool": ["", "x"]}
    fit = {"int": "1", "float": "1.5", "str": "'s'", "str.upper": "'S'", "half": "0.5", "bool": "False"}
    lines = ["p = argparse.ArgumentParser(prog='prog')"]
    dests: dict[str, str] = {}
    words: list[list[str]] = []
    acts = r.random() < 0.5
    for n in range(r.randint(1, 4)):
        d = f"opt{n}" if r.random() < 0.8 else "opt"
        if d in dests:
            continue
        what = r.choice(["store", "store", "store", "store_true", "count", "append", *(["Put", "Put", "Twice", "More", "Flag"] if acts else [])])
        kind = r.choice(list(typed))
        default = r.choice(["", "", f", default={fit[kind]}", f", default={fit[kind]}", ", default='5'", f", default={r.choice(KINDS)}"])
        if what in ("store_true", "Flag", "count"):
            kind, default = ("bool" if what == "store_true" else "int"), r.choice(["", ", default=0"]) if what == "count" else ""
            words.append([f"--{d}"])
        else:
            words.append([f"--{d}", r.choice(typed[kind])])
        text = f"type={kind}" if what not in ("store_true", "Flag", "count") and kind != "str" else ""
        action = "" if what == "store" else f"action={what}" if what[0].isupper() else f"action={what!r}"
        lines.append(f"p.add_argument('--{d}'" + "".join(f", {t}" for t in (action, text) if t) + default + (", required=True" if r.random() < 0.1 else "") + ")")
        dests[d] = kind
    names = [*dests, "own", "option"]
    kinds = {**dests, "own": r.choice(list(fit)), "option": r.choice(list(fit))}
    values = {**fit, "str.upper": "'T'"}
    classes = []
    for i in range(3):
        base = f"(K{r.randrange(i)})" if i and r.random() < 0.3 else ""
        fields = r.sample(names, r.randint(1, len(names)))
        lines.append(f"class K{i}{base}:")
        if r.random() < 0.3:
            f = r.choice(names)
            lines.append(f"    {f} = {values[kinds[f]]}")
        lines += ["    def __init__(self):"] + (["        super().__init__()"] if base else [])
        lines += [f"        self.{f} = {values[kinds[f]] if r.random() < 0.85 else r.choice(KINDS)}" for f in fields]
        for f in fields:
            lines += [f"    def of_{f}(self):", f"        v = self.{f}", "        return v"]
        lines += ["    def show(self):", f"        print('K{i}')"]
        for f in names:
            if f in fields:
                lines.append(f"        print({f!r}, type(self.{f}).__name__, repr(self.{f}), repr(self.of_{f}()))")
            elif r.random() < 0.7:
                lines.append(f"        if hasattr(self, {f!r}): print({f!r}, repr(self.{f}))")
        classes.append((f"K{i}", fields))
    lines += [f"k{i} = K{i}()" for i in range(3)]
    for _ in range(r.randint(1, 3)):
        i = r.randrange(3)
        argv = [w for ws in words if r.random() < 0.6 for w in ws] + (["--wrong"] if r.random() < 0.1 else [])
        call = r.choice([f"p.parse_args({argv}, k{i})", f"p.parse_args({argv}, namespace=k{i})", f"getattr(p, 'parse_args')({argv}, k{i})",
                         f"p.parse_known_args({argv}, k{i})[0]", f"p.parse_args({argv}, K{i}())", f"parse({argv}, k{i})", f"filled({argv}, k{i})", f"p.parse_args({argv})"])
        if "filled(" in call:
            lines += ["def filled(argv, o):", "    return p.parse_args(argv, namespace=o)"]
        if "parse(" in call:
            lines.append("parse = p.parse_args")
        lines += ["try:", f"    got = {call}"]
        f = r.choice(classes[i][1]) if "k" in call.split("]")[-1] else r.choice(list(dests))
        lines += [f"    print(type(got.{f}).__name__, got.{f})", "except SystemExit as e:", "    print('exit', e.code)", "except (AttributeError, TypeError) as e:", "    print(type(e).__name__)"]
        lines.append(f"k{i}.show()")
    for i in range(3):
        f = r.choice(classes[i][1])
        lines += [f"def sum{i}(k, n):", f"    t = k.{f}", "    for _ in range(n):", f"        t = add(t, k.{f})", "    return t", f"print(sum{i}(k{i}, 2))", f"k{i}.show()"]
    return HEAD + (ACTIONS if acts else "") + "\n".join(lines) + "\n"


def program(seed: int) -> str:
    if seed % 3:
        return quiet(seed)
    r = random.Random(seed)
    lines = ["p = argparse.ArgumentParser(prog='prog')"]
    dests: list[str] = []
    words: list[list[str]] = []
    for n in range(r.randint(1, 4)):
        text, dest, given = argument(r, n, "p")
        lines.append(text)
        dests.append(dest)
        words.append(given)
    acts = r.random() < 0.5
    if acts:
        for n in range(r.randint(1, 2)):
            act = r.choice(["Put", "Twice", "Flag", "More", "Keeps"])
            dest = r.choice([f"act{n}", r.choice(dests)])
            more = r.choice(["", ", type=int", ", default=3", ", default='4', type=float"])
            if act == "Flag":
                more = r.choice(["", ", default=2.5"])
            if act == "Twice" and r.random() < 0.5:
                more += ", times=3"
            lines.append(f"{r.choice(['', 'act = '])}p.add_argument('--do{n}', dest={dest!r}, action={act}{more})")
            dests.append(dest)
            words.append([f"--do{n}"] + ([] if act == "Flag" else ["5"]))
    if r.random() < 0.2:
        lines.append(f"p.set_defaults({r.choice(dests)}={r.choice(KINDS)})")
    if r.random() < 0.2:
        lines += ["subs = p.add_subparsers(dest='command')", "sub = subs.add_parser('go')", "sub.add_argument('--deep', type=int, default=1)"]
        if acts:
            lines.append("sub.add_argument('--act', action=Put, type=float)")
            words.append(["go", "--deep", "4", "--act", "2"])
        else:
            words.append(["go", "--deep", "4"])
        dests += ["deep", "command"]
    dests = list(dict.fromkeys(dests))
    names = [*dests, "own", "other"]
    classes: list[str] = []
    for i in range(r.randint(2, 3)):
        base = r.choice(classes) if classes and r.random() < 0.4 else ""
        fields = r.sample(names, r.randint(1, min(4, len(names))))
        lines += [f"class C{i}({base}):" if base else f"class C{i}:"]
        if r.random() < 0.35:
            lines.append(f"    {r.choice(names)} = {r.choice(KINDS)}")
        lines += ["    def __init__(self, x):"] + (["        super().__init__(x)"] if base else [])
        lines += [f"        self.{f} = {r.choice(['x', r.choice(KINDS), r.choice(KINDS)])}" for f in fields]
        if r.random() < 0.25:
            f = r.choice(names)
            lines += [f"    def get(self):", f"        return self.{f} if hasattr(self, {f!r}) else None"]
        if r.random() < 0.2 and not base:
            f = r.choice(dests)
            if f not in fields and not any(x.startswith(f"    {f} =") for x in lines[-12:]):
                lines += ["    @property", f"    def {f}(self):", "        return self.hidden if hasattr(self, 'hidden') else 1",
                          f"    @{f}.setter", f"    def {f}(self, v):", "        self.hidden = v"]
        classes.append(f"C{i}")
    lines += [f"def work(v):", "    try:", "        return v * 2", "    except TypeError:", "        return 'no product'"]
    lines += ["def show(what, o):", f"    print(what, [(n, type(getattr(o, n)).__name__, repr(getattr(o, n))) for n in {names!r} if hasattr(o, n)])"]
    lines += [f"{c.lower()} = {c}({r.choice(KINDS)})" for c in classes] + [f"{c.lower()}b = {c}({r.choice(KINDS)})" for c in classes]
    objects = [c.lower() for c in classes]
    for n in range(r.randint(1, 4)):
        o = r.choice(objects)
        argv: list[str] = []
        positional: list[str] = []
        late: list[str] = []
        for w in words:
            if w and w[0] == "go":
                late = w if r.random() < 0.7 else []
            elif w and w[0].startswith("--") and r.random() < 0.6:
                argv += w
            elif w and not w[0].startswith("--") and r.random() < 0.9:
                positional += w
        given = repr(positional + argv + late + (["--wrong"] if r.random() < 0.1 else []))
        call = r.choice([
            f"p.parse_args({given}, {o})", f"p.parse_args({given}, namespace={o})", f"p.parse_args(namespace={o}, args={given})",
            f"getattr(p, 'parse_args')({given}, {o})", f"getattr(p, joined('parse', '_args'))({given}, {o})", f"p.parse_known_args({given}, {o})[0]",
            f"parse({given}, {o})", f"passes(p).parse_args({given}, {o})", f"passes([p, 1])[0].parse_args({given}, {o})",
            f"passes(p.parse_args)({given}, {o})", f"p.parse_args(*({given}, {o}))", f"p.parse_args({given}, **{{'namespace': {o}}})",
            f"p.parse_args({given}, argparse.Namespace(own=1))", f"p.parse_args({given}, None)", f"fill(p, {o}, {given})", f"p.parse_intermixed_args({given}, {o})",
        ])
        lines += ([f"parse = {r.choice(['p.parse_args', 'p.parse_args', "getattr(p, joined('parse', '_args'))"])}"] if "parse(" in call else [])
        if "fill(" in call:
            lines += ["def fill(q, o, argv):", "    return q.parse_args(argv, o)"]
        lines += ["try:", f"    got = {call}", f"    print(got is {o})", "    show('got', got)", "except SystemExit as e:", "    print('exit', e.code)"]
        lines += ["except (TypeError, AttributeError) as e:", "    print(type(e).__name__)"]
        lines += [f"show({o!r}, {o})"]
        d = r.choice(dests)
        lines += [f"if hasattr({o}, {d!r}):", f"    y = {o}.{d}", "    print(work(y), [y, y])"]
        if r.random() < 0.3:
            lines += [f"{o}.{d} = {r.choice(KINDS)}", f"print({o}.{d})"]
    lines += [f"show({o!r}, {o})" for o in objects] + [f"show('{o}b', {o}b)" for o in objects]
    f = r.choice(names)
    lines += [f"print([work(o.{f}) for o in [{', '.join(x + 'b' for x in objects)}] if hasattr(o, {f!r})])"]
    if acts:
        lines += ["print(More.log, type(Keeps.kept).__name__)", "if Keeps.kept is not None: show('kept', Keeps.kept)"]
    return HEAD + (ACTIONS if acts else "") + "\n".join(lines) + "\n"


if __name__ == "__main__":
    sys.exit(main(program, __doc__))
