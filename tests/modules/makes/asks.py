# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""is_type(x, T) and narrow(T, x) of snakehead.types: of containers of both modes, by the types of their items."""
import json

import lib
from snakehead.types import is_type, make, narrow


def tried(f):
    try:
        return f()
    except TypeError as e:
        return f"TypeError: {e}"


def lists():
    xs = json.loads("[1, 2]")
    print(is_type(xs, list[int]), is_type(xs, list[float]), is_type(xs, list[int | None]), is_type(xs, list[str]), is_type(xs, dict[str, int]))
    print(is_type([1, True], list[int]), is_type([1, None], list[int | None]), is_type([1, "a"], list[int | str]), is_type([], list[int]), is_type(5, list[int]))
    print(is_type([lib.Circle(), lib.Shape()], list[lib.Shape]), is_type([lib.Circle(), lib.Shape()], list[lib.Circle]), is_type([lib.Circle(), None], list[lib.Circle | None]))
    print(is_type([[1], [2, 3]], list[list[int]]), is_type([[1], ["a"]], list[list[int]]), is_type([{1}], list[set[int]]), is_type([{"a"}], list[set[int]]), is_type([{"a": 1}], list[dict[str, int]]))
    print(is_type([(1, "a")], list[tuple[int, str]]), is_type([(1, 2)], list[tuple[int, str]]))


def others():
    d = json.loads('{"a": [1], "b": [2]}')
    print(is_type(d, dict[str, list[int]]), is_type(d, dict[str, list[str]]), is_type(d, dict[int, list[int]]), is_type({}, dict[str, int]))
    print(is_type((1, "a"), tuple[int, str]), is_type((1, 2, 3), tuple[int, ...]), is_type((1, 2, 3), tuple[int, int]), is_type((), tuple[int, ...]))
    print(is_type({1, 2}, set[int]), is_type({1, "a"}, set[int]), is_type(frozenset([1]), frozenset[int]), is_type(frozenset([1]), set[int]), is_type({1}, frozenset[int]))


def typed():
    fs = make(list[float], [1])
    print(is_type(fs, list[float]), is_type(fs, list[int]))
    held = lib.Holds([1.5]).xs
    print(is_type(held, list[float]), is_type(held, list[int]))
    print(is_type(make(dict[str, list[int]], {"a": [1]}), dict[str, list[int]]), is_type(make(list[list[int]], [[1]]), list[list[int]]))


def narrowed():
    xs = [1, 2]
    print(narrow(list[int], xs) is xs, xs)
    print(tried(lambda: narrow(list[int], ["a"])), tried(lambda: narrow(dict[str, int], 5)), tried(lambda: narrow(list[float], [1])))


def given():
    xs = json.loads("[1, 2]")
    print(lib.look(xs), xs, lib.look({"a": 1}), lib.look({}), lib.look((1, "b")), lib.look(5), lib.look(["a"]))
    print(lib.grow([0]), lib.grow(["a"]), lib.grow(None))
    print(lib.summed([1, 2]), tried(lambda: lib.summed([1, "x"])), tried(lambda: lib.summed(None)))
    print(lib.Keeps([1, 2]).size(), lib.Keeps("ab").size())


def after(f, *args):
    """What the list takes after typed code asked for its type"""
    xs = json.loads("[1, 2]")
    f(xs, *args)
    xs.append("a")
    return xs


def refused(change, back):
    """A change that CPython alone makes, and takes back"""
    try:
        change()
    except TypeError:
        return "refused"
    back()
    return "refused"


def held():
    print(after(lib.look), after(lib.summed), after(lib.grow), after(lib.passed, 2), after(lib.passed, 9))
    xs = json.loads("[1, 2]")
    print(lib.meanwhile(xs, lambda: print(refused(lambda: xs.append("a"), xs.pop))), lib.meanwhile(xs, lambda: xs.append(3)), xs)
    xs.append("a")
    print(xs)
    ys = json.loads("[1, 2]")
    k = lib.Kept(ys)
    ys.append(3)
    print(k.xs is ys, k.xs, refused(lambda: ys.append("a"), ys.pop))
    zs = json.loads("[1, 2]")
    k = lib.kept(zs)
    zs.append(3)
    print(k.xs is zs, k.xs, refused(lambda: zs.append("a"), zs.pop))


if __name__ == "__main__":
    lists()
    others()
    typed()
    narrowed()
    given()
    held()
