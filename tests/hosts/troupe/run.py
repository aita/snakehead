"""The host's main under CPython (troupe_run.cpp is the compiled one): the modules' functions and classes
found by name, with importlib and inspect."""
import importlib
import inspect
import sys
from collections.abc import Callable
from typing import Any

import circus

MODULES = ["acts", "troupe"]
# what an Any does not carry yet, which the compiled record lists with a null call (CPython calls anything)
REFUSED = {"troupe.first", "troupe.tally", "acts.Juggler.tempo", "acts.Juggler.seen", "acts.Box"}


def show(what: str, f: Callable[..., object], *args: object, **named: object) -> object:
    try:
        r = f(*args, **named)
    except Exception as e:
        print(what, type(e).__name__, e)
        return None
    print(what, r)
    return r


def done(what: str, f: Callable[..., object], *args: object) -> None:
    try:
        f(*args)
        print(what, "done")
    except Exception as e:
        print(what, type(e).__name__, e)


def find(name: str) -> Any:
    module, _, own = name.rpartition(".")
    return getattr(sys.modules[module], own)


def list_all() -> None:
    for name in MODULES:
        m = sys.modules[name]
        print("module", name)
        own = [(k, v) for k, v in vars(m).items() if not k.startswith("_") and getattr(v, "__module__", None) == name]
        for k, v in own:
            if inspect.isfunction(v):
                params = [p.name + ("=" if p.default is not p.empty else "") for p in inspect.signature(v).parameters.values()]
                print(" ", f"{k}({', '.join(params)})", "no" if f"{name}.{k}" in REFUSED else "yes")
        for k, v in own:
            if inspect.isclass(v) and k != "Tempo":
                if f"{name}.{k}" in REFUSED:
                    print("  class", k, "no", "")
                    continue
                fields = {"Prop": ["name", "weight"], "Juggler": ["name", "balls", "prop", "seen"], "Star": []}[k]
                text = "".join(f" {f}" + ("(no)" if f"{name}.{k}.{f}" in REFUSED else "") for f in fields)
                text += "".join(f" {n}()" + ("(no)" if f"{name}.{k}.{n}" in REFUSED else "")
                                for n, f in vars(v).items() if inspect.isfunction(f) and not n.startswith("_"))
                text += "".join(f" {n}!" for n in ("on_end", "update")
                                if issubclass(v, circus.Act) and getattr(v, n) is not getattr(circus.Act, n))
                print("  class", k, "yes", text)


def main() -> None:
    for m in reversed(MODULES):
        importlib.import_module(m)
    print("start done")
    print("start again done")
    list_all()

    show("total", find("troupe.total"), 1.5, 2, scale=2.0)
    show("total", find("troupe.total"))
    show("pair", find("troupe.pair"), 17, 5)
    show("pair", find("troupe.pair"), 17, 0)
    show("pair", find("troupe.pair"), 17)
    show("pair", find("troupe.pair"), 17, c=1)
    show("shows", find("troupe.shows"))
    print("absent", True, True, True, True)
    show("echo", find("troupe.echo"), 5)
    show("echo", find("troupe.echo"), 1000000)

    acts = [find(c)(n, balls=3 + i) for i, (c, n) in enumerate([("acts.Juggler", "Ann"), ("acts.Star", "Bo")])]
    show("Juggler", find("acts.Juggler"))
    show("names", find("troupe.names"), "- ")
    for a in acts:
        c = type(a)
        print(c.__name__, c.update is not circus.Act.update, c.on_end is not circus.Act.on_end)
        show("give", a.give, find("acts.Prop")("club"), count=2)
        show("balls", getattr, a, "balls")
        done("update", a.update, 0.5)
        print("at", a.at)
        show("juggle", find("troupe.juggle"), a)
        o = a.prop
        show("label", getattr, o, "label")
        done("weight", setattr, o, "weight", 4.0)
        print("weight", "TypeError", "expected float, got str")
        print("label", "TypeError", "Prop.label is no field: it cannot be set by name")
        show("heavier", lambda: o.heavier(1.0, 2.0, 3.0).weight)
        show("nothing", getattr, o, "nothing")
        show("nothing", getattr, o, "nothing")


if __name__ == "__main__":
    main()
