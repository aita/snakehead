# SPDX-License-Identifier: MIT
"""Random programs of dynamic code that read what argparse's parse_args() gives, against CPython.

    python tests/argparse_types_random_test.py [--seeds A:B] [--cpp] [--keep DIR]

Parsers with options and positionals of every action, `type`, `default`, `const`, `nargs` and `required`, groups, subcommands, set_defaults(), and
programs that do something else to a parser, an action or the result: a default changed later, setattr(), vars(), a parser given to what may be
anything. The values go to functions whose parameters take their types from them. The compiler gives `args.x` the type of what add_argument() says
(docs/design/flow-types.md, 22): a value of another kind that it did not count gives another text here, or a TypeError. The register VM runs
each; with --cpp the C++ path too.
"""

from __future__ import annotations

import random
import sys

from stored_methods_random_test import main

HEAD = '''# snakehead: mode=python
import argparse
import sys


def joined(*parts):
    return "".join(parts)


def half(s):
    return int(s) / 2


def mixed(s):
    return int(s) if s.isdigit() else s


def either(s):
    return None if s == "0" else float(s)


class Level:
    def __init__(self, text):
        self.text = text

    def __repr__(self):
        return "Level " + self.text


def told(what, x):
    print(what, type(x).__name__, repr(x))


def add(x, y):
    try:
        return x + y
    except TypeError:
        return "no sum"


def passes(x):
    return x


def parsed(p, argv):
    try:
        return p.parse_args(argv)
    except SystemExit as e:
        print("exit", e.code)
        return None


'''

TYPES = {
    "int": ["3", "12", "-4"],
    "float": ["2.5", "7"],
    "str": ["ab", "9"],
    "bool": ["", "x"],
    "half": ["5"],
    "mixed": ["5", "five"],
    "either": ["0", "1.5"],
    "Level": ["low"],
    "lambda s: s * 2": ["q"],
    "lambda s: len(s)": ["abc"],
}
VALUES = ["1", "0", "2.5", "'7'", "'text'", "None", "True", "[1]", "(1, 2)", "argparse.SUPPRESS"]


def of(r: random.Random, kinds: list[str]) -> str:
    return r.choice(kinds)


def argument(r: random.Random, n: int, at: str) -> tuple[str, str, list[str]]:
    """A statement that adds an argument, the name that the result has for it, and words of a command line that give it."""
    positional = r.random() < 0.2
    name = f"{r.choice(['size', 'rate', 'long-name', 'x'])}{n}"
    dest = name = name.replace("-", "_") if positional else name
    dest = dest.replace("-", "_")
    parts = [repr(name)] if positional else r.choice([[repr(f"--{name}")], [repr(f"-{'abcdefgijk'[n]}"), repr(f"--{name}")]])
    words = [] if positional else [f"--{name}"]
    action = "store" if positional else r.choice(["store"] * 6 + ["store_true", "store_false", "store_const", "append", "count", "append_const", "extend", "bool"])
    if not positional and r.random() < 0.15:
        dest = f"other{r.randint(0, 2)}"
        parts.append(f"dest={dest!r}")
    if action == "bool":
        parts.append("action=argparse.BooleanOptionalAction")
        words = r.choice([words, [f"--no-{name}"]])
    elif action != "store" or r.random() < 0.1:
        parts.append(f"action={action!r}")
    kind = r.choice(list(TYPES))
    nargs = None
    if action in ("store", "append", "extend"):
        if kind != "str" or r.random() < 0.3:
            parts.append(f"type={kind}")
        given = [r.choice(TYPES[kind])]
        if r.random() < 0.35 or action == "extend":
            nargs = r.choice(["'?'", "'*'", "'+'", "1", "2"]) if action != "extend" else r.choice(["'*'", "'+'"])
            parts.append(f"nargs={nargs}")
            if nargs == "2":
                given = [r.choice(TYPES[kind]) for _ in range(2)]
            elif nargs in ("'?'", "'*'") and r.random() < 0.3:
                given = []
            if nargs == "'?'" and action == "store" and not positional and r.random() < 0.6:
                parts.append(f"const={of(r, VALUES[:-1])}")
        words = words + given if not any(g.startswith("-") for g in given) else []
    elif action in ("store_const", "append_const"):
        parts.append(f"const={of(r, VALUES[:-1])}")
    if r.random() < 0.5:
        if action in ("append", "append_const", "extend"):
            parts.append(f"default={r.choice(['None', '[]', '[1]'])}")
        elif action == "count":
            parts.append(f"default={r.choice(['0', '1', 'None', '1.5'])}")
        elif not (action == "store" and kind in ("half", "int", "float", "either")):
            parts.append(f"default={of(r, VALUES)}")
        else:
            parts.append(f"default={r.choice([v for v in VALUES if v != repr('text')])}")
    if not positional and r.random() < 0.15:
        parts.append(f"required={r.choice(['True', 'True', 'False', 'passes(True)'])}")
    return f"{at}.add_argument({', '.join(parts)})", dest, words


def program(seed: int) -> str:
    r = random.Random(seed)
    lines = ["p = argparse.ArgumentParser(prog='prog')"]
    at = ["p"]
    if r.random() < 0.3:
        lines.append("g = p.add_argument_group('more')")
        at.append("g")
    dests: list[str] = []
    words: list[list[str]] = []
    for n in range(r.randint(1, 5)):
        text, dest, given = argument(r, n, r.choice(at))
        lines.append(text)
        dests.append(dest)
        words.append(given)
    sub: list[str] = []
    if r.random() < 0.2:
        lines.append(f"subs = p.add_subparsers({r.choice(['', 'dest=' + repr('command'), 'dest=' + repr('command') + ', required=True'])})")
        lines.append("first = subs.add_parser('first')")
        text, dest, given = argument(r, 7, "first")
        lines.append(text)
        dests += [dest, "command"]
        sub = ["first", *given]
        if r.random() < 0.5:
            lines.append(f"first.set_defaults({r.choice(dests)}={of(r, VALUES[:-1])})")
    d = r.choice(dests)
    v = of(r, VALUES[:-1])
    k = r.randint(0, len(d))
    computed = f"joined({d[:k]!r}, {d[k:]!r})"
    if r.random() < 0.35:
        lines += r.choice(
            [
                [f"p.set_defaults({d}={v})"],
                [f"p.set_defaults(**{{{d!r}: {v}}})"],
                [f"a = p.add_argument('--late')", f"a.default = {v}"],
                ["a = passes([p.add_argument('--late', type=int)])", f"a[0].default = {v}", "a[0].type = str"],
                [f"p._defaults[{d!r}] = {v}"],
                ["p.register('type', None, str.upper)"],
                ["for q in [p, 'x']:", f"    if not isinstance(q, str): q.add_argument('--late', default={v})"],
                ["setattr(p, '_defaults', {" + repr(d) + ": " + v + "})"],
                ["for a in p._actions:", "    if a.dest != 'help': a.default = None"],
            ]
        )
        dests.append("late")
        words.append(r.choice([[], ["--late", "3"]]))
    wrong = r.random() < 0.06
    after: list[str] = []
    if r.random() < 0.3:
        after = r.choice(
            [
                [f"args.{d} = {v}"],
                [f"setattr(args, {computed}, {v})"],
                [f"setattr(args, {d!r}, {v})"],
                [f"vars(args)[{computed}] = {v}"],
                [f"args.__dict__[{d!r}] = {v}"],
                [f"vars(args).update({d}={v})"],
                ["xs = [args, 1]", f"xs[0].{d} = {v}"],
                ["xs = {'a': args}", f"setattr(passes(xs['a']), {computed}, {v})"],
                [f"args = argparse.Namespace({d}={v}, late=1)"],
                ["args = passes(args)", "args.late = 'z'"],
            ]
        )
    for n, d in enumerate(dict.fromkeys(dests)):
        lines += r.choice(
            [
                [f"def work{n}(v):", "    w = v", "    return [w, w]"],
                [f"def work{n}(v, times=2):", "    t = v", "    for _ in range(times):", "        t = t + v", "    return t"],
                [f"def work{n}(v):", "    if v is None:", "        return 'none'", "    return v * 2"],
                [f"class Work{n}:", "    def __init__(self, v):", "        self.v = v", "    def both(self):", "        return self.v, self.v", f"def work{n}(v):", f"    return Work{n}(v).both()"],
                [f"def work{n}(v):", "    return f'{v}' + str(v)"],
            ]
        )
    # (a class with fields of the same names: an attribute of the name is not always of its)
    fields = r.sample(list(dict.fromkeys(dests)), k=r.randint(0, len(set(dests))))
    lines += ["class Other:", "    def __init__(self):", "        self.own = 1", *[f"        self.{d} = {r.choice(['2.5', '3', repr('s'), '[1.5]'])}" for d in fields]]
    lines += ["def reads(o):", "    print(o.own if isinstance(o, Other) else 'result')", *[f"    if hasattr(o, {d!r}): told({d!r}, o.{d})" for d in fields]]
    lines += ["reads(Other())"]
    lines += ["def use(argv):", "    args = parsed(p, argv)" if r.random() < 0.5 else "    args = p.parse_args(argv)"]
    if "parsed(" in lines[-1]:
        lines.append("    if args is None: return")
    lines += ["    " + x for x in after]
    lines.append("    reads(args)")
    lines.append(f"    for o in [args, Other()]: print([o.{fields[0]}] if hasattr(o, {fields[0]!r}) else None)" if fields else "    print(args is None)")
    for n, d in enumerate(dict.fromkeys(dests)):
        safe = f"    if hasattr(args, {d!r}): "
        x = f"args.{d}"
        lines.append(safe + f"told({d!r}, {x})")
        lines.append(safe + f"print(add({x}, {r.choice([x, '1', '0.5'])}))")
        lines += ["    try:", "    " + safe + f"print(work{n}({x}))", "    except TypeError as e:", "        print('TypeError')"]
        if r.random() < 0.5:
            lines += [safe.rstrip(), f"        y = {x}", f"        if y is not None and y != 3: told('y', y)", "        z = [y, y]", "        print(z)"]
        if r.random() < 0.3:
            lines.append(safe + f"{x} = add({x}, {x}); told('again', {x})")
    for _ in range(3):
        argv: list[str] = []
        positional = []
        for w in words:
            if w and w[0].startswith("--") and r.random() < 0.6:
                argv += w
            elif w and not w[0].startswith("--") and (r.random() < 0.9 or not wrong):
                positional += w
        argv = positional + argv
        if sub and r.random() < 0.8:
            argv = argv + sub
        lines += ["try:", f"    use({argv!r})", "except SystemExit as e:", "    print('exit', e.code)", "except (TypeError, AttributeError, ValueError) as e:", "    print(type(e).__name__)"]
    return HEAD + "\n".join(lines) + "\n"


if __name__ == "__main__":
    sys.exit(main(program, __doc__))
